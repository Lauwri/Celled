class_name Brain
extends RefCounted
## Utility-based controller for autonomous organisms. Uses exactly the same inputs and
## validated requests as a human player; holds no reference to its organism (no cycles).

var prof: Dictionary = {}
var is_bot: bool = false         # deathmatch / sandbox participant standing in for a player
var state: String = "wander"
var target: int = -1
var wander: float = 0.0
var migrate_to: Vector2 = Vector2.INF
var migrate_t: float = 0.0
var home_pt: Vector2 = Vector2.ZERO
var kin_of: int = -1             # organism to stay near (offspring / fragments)
var grow_t: float = 0.0
var aggr: float = 0.3
var fear: float = 0.6
var curiosity: float = 0.5
var social: float = 0.0
var diet: Array = ["plant", "meat", "debris"]
var tags: Array = []
var plan: Array = []
var wish: Array = []
var max_cells: int = 6
var skill: float = 1.0
var hold_t: float = 0.0
var chase_id: int = -1           # the prey currently being run down
var chase_t: float = 0.0         # seconds spent on it without landing a hit
var bored_of: int = -1           # prey that got away: ignored until bored_until
var bored_until: float = 0.0
var winded_until: float = 0.0    # after a failed chase the hunter catches its breath before hunting anything


func setup(sim: Sim, o: Organism, sd: Dictionary) -> void:
	prof = sd
	var tr: Dictionary = sd.get("traits", {})
	aggr = float(tr.get("aggression", 0.3))
	fear = float(tr.get("fear", 0.6))
	curiosity = float(tr.get("curiosity", 0.5))
	social = float(tr.get("social", 0.0))
	diet = sd.get("diet", diet)
	tags = sd.get("tags", [])
	plan = sd.get("plan", [])
	wish = sd.get("wish", [])
	max_cells = int(sd.get("max_cells", 6))
	wander = sim.rng.randf() * TAU
	home_pt = o.pos
	skill = float(sim.diff["accuracy"])


static func for_fragment(sim: Sim, f: Organism, parent: Organism) -> Brain:
	var b := Brain.new()
	if parent.species != "" and Content.species.has(parent.species):
		b.setup(sim, f, Content.species[parent.species])
	else:
		b.setup(sim, f, kin_profile(f, parent.is_boss))
	b.kin_of = parent.id
	if parent.brain != null:
		b.is_bot = false
	return b


static func restore(sim: Sim, o: Organism) -> Brain:
	if o.is_boss and Content.bosses.has(o.boss_id):
		var bb := BossBrain.new()
		bb.setup_boss(sim, o, Content.bosses[o.boss_id])
		return bb
	var b := Brain.new()
	if o.species != "" and Content.species.has(o.species):
		b.setup(sim, o, Content.species[o.species])
	else:
		b.setup(sim, o, kin_profile(o, false))
		b.kin_of = o.parent_id
	return b


## Synthetic profile for organisms without an archetype (player offspring, fragments, boss spawn).
static func kin_profile(o: Organism, hostile_minion: bool) -> Dictionary:
	var off: int = int(o.type_counts.get("offensive", 0))
	var plan_types: Array = []
	for bc in o.genome.cells:
		plan_types.append(bc[2])
	return {"id": "", "name": "Offspring", "diet": ["plant", "meat", "debris"], "tags": ["minion"] if hostile_minion else ["kin"],
		"plan": plan_types, "wish": [], "max_cells": maxi(o.genome.cells.size(), 2),
		"traits": {"aggression": 0.9 if hostile_minion else (0.6 if off > 0 else 0.1), "fear": 0.2 if hostile_minion else 0.6, "curiosity": 0.5, "social": 0.6}}


func befriends(t: Organism) -> bool:
	if not tags.has("symbiont"):
		return false
	return int(t.type_counts.get("offensive", 0)) == 0 or t.owner >= 0


func accepts_bond(sim: Sim, me: Organism, other: Organism) -> bool:
	if me.lineage == other.lineage:
		return true
	return tags.has("symbiont") and sim.time - me.last_hit_t > 6.0 and me.bonds.is_empty()


static func can_hurt(a: Organism, b: Organism) -> bool:
	var st: Dictionary = a.stats
	if int(a.type_counts.get("offensive", 0)) > 0 or float(st["core_contact"]) > 0.0:
		return true
	if float(b.stats["mass"]) < float(st["mass"]) * Content.b("engulf_mass_ratio"):
		return true
	return a.all_abilities.has("discharge") or a.all_abilities.has("toxin_cloud") or a.all_abilities.has("latch")


func think(sim: Sim, o: Organism) -> void:
	var st: Dictionary = o.stats
	var interval: float = sim.dt * float(Content.balance["ai_think_ticks"]) * float(sim.diff["think_mul"])
	grow_t += interval
	if migrate_t > 0.0:
		migrate_t -= interval
	if hold_t > 0.0:
		hold_t -= interval
	if o.attach_to >= 0:
		_think_attached(sim, o)
		return
	var light: float = float(o.env.get("light", 1.0))
	var sense: float = float(st["sense_f"]) * clampf(0.45 + 0.55 * light + 0.55 * float(st["dark_sense"]), 0.45, 1.0) * (1.0 + float(st["light_sense"]) * light) * (0.6 + 0.4 * skill)
	var e_frac: float = o.energy / float(st["energy_cap"])
	var my_power: float = float(st["power"]) * (0.5 + 0.5 * o.hp_cache)
	var can_fight: bool = int(o.type_counts.get("offensive", 0)) > 0 or float(st["core_contact"]) > 0.0 or o.all_abilities.has("discharge")
	var threat: Organism = null
	var threat_d: float = 0.0
	var prey: Organism = null
	var prey_v: float = 0.0
	var friend: Organism = null
	var friend_v: float = 0.0
	var host: Organism = null
	var kin: Organism = null
	var flock := Vector2.ZERO
	var flock_n: int = 0
	var parasite: bool = tags.has("parasite") or o.all_abilities.has("latch") and int(o.type_counts.get("offensive", 0)) == 0
	for t in sim.query_orgs(o.pos, sense):
		if t.id == o.id:
			continue
		var dist: float = maxf(o.pos.distance_to(t.pos) - o.radius - t.radius, 1.0)
		if t.effects.has("camo") and not o.flags.has("detect_motion") and dist > 45.0:
			continue
		if t.id == kin_of:
			kin = t
		if not sim.hostile(o, t):
			if t.species == o.species and social > 0.0:
				flock += t.pos
				flock_n += 1
			continue
		var prox: float = clampf(1.0 - dist / sense, 0.05, 1.0)
		var t_power: float = float(t.stats["power"]) * (0.5 + 0.5 * t.hp_cache)
		# --- danger assessment
		if can_hurt(t, o):
			var t_aggr: float = 1.0
			if t.brain != null:
				t_aggr = t.brain.aggr
				if t.brain.tags.has("ambush") and t.brain.state != "hunt":
					t_aggr *= 0.3
			var d: float = t_aggr * (t_power / (my_power + 0.6)) * (0.35 + 0.65 * prox)
			if float(t.stats["lure"]) > 0.0 and light < 0.35 and not o.flags.has("biolum") and dist > 110.0 and curiosity > 0.3:
				d = -0.4 * curiosity  # lured toward the pretty light
			if d > threat_d or (d < 0.0 and threat == null):
				threat_d = d
				threat = t
		# --- prey assessment
		if aggr > 0.05 and can_fight or float(t.stats["mass"]) < float(st["mass"]) * Content.b("engulf_mass_ratio"):
			if not t.is_boss and (diet.has("meat") or is_bot) and not (t.id == bored_of and sim.time < bored_until):
				var v: float = clampf(1.3 - t_power / (my_power * 1.15 + 0.3), 0.0, 1.3) * (0.4 + 0.6 * prox)
				if t.hp_cache < 0.5:
					v *= 1.3
				if is_bot and (t.owner >= 0 or (t.brain != null and t.brain.is_bot)):
					v *= 1.15
				if v > prey_v:
					prey_v = v
					prey = t
		if parasite and float(t.stats["mass"]) > float(st["mass"]) * 1.2 and t.attach_to < 0:
			if host == null or t.stats["mass"] > host.stats["mass"]:
				host = t
		if tags.has("symbiont") and befriends(t):
			var fv: float = float(t.stats["mass"]) * (1.5 - t.hp_cache)
			if fv > friend_v:
				friend_v = fv
				friend = t
	# --- food
	var food_pos := Vector2.INF
	var food_score: float = 0.0
	if e_frac < 0.97 or o.biomass < float(st["biomass_cap"]) * 0.95 or is_bot:
		var fr: float = minf(sense, 300.0)
		var best_d: float = fr * fr
		var f: FoodField = sim.food
		var n: int = 0
		for i in f.query(o.pos, fr):
			n += 1
			if n > 70:
				break
			var kind: String = Content.foods[f.type[i]]["kind"]
			if kind != "gene" and not diet.has(kind):
				continue
			var dd: float = Vector2(f.px[i], f.py[i]).distance_squared_to(o.pos)
			if kind == "gene":
				dd *= 0.3
			if dd < best_d:
				best_d = dd
				food_pos = Vector2(f.px[i], f.py[i])
		if food_pos != Vector2.INF:
			food_score = 0.45 + 0.55 * (1.0 - sqrt(best_d) / fr)
	# --- utilities
	var hurt_boost: float = 1.6 if o.hp_cache < 0.45 else 1.0
	var u_flee: float = fear * maxf(threat_d, 0.0) * hurt_boost if threat != null else 0.0
	if threat != null and threat_d > 0.0 and sim.time - o.last_hit_t < 1.5 and not can_fight:
		u_flee = maxf(u_flee, 0.9)
	var u_hunt: float = aggr * float(sim.diff["aggression"]) * prey_v * (1.25 - 0.5 * e_frac)
	if sim.time < winded_until:
		u_hunt = 0.0
	var u_feed: float = (1.15 - 0.6 * e_frac) * food_score
	if is_bot:
		u_feed = maxf(u_feed, 0.5 * food_score)
	var u_env: float = o.stress * 1.6
	var pref: float = float(prof.get("biomes", {}).get(o.biome, 1.0 if prof.get("biomes", {}).is_empty() else 0.0))
	if pref <= 0.0 and not is_bot:
		u_env = maxf(u_env, 0.55)
	if is_bot and o.stress > 0.2:
		u_env = maxf(u_env, 1.3)   # match bots treat lethal water (heat, toxins, a dying habitat) as the first priority
	var u_lure: float = 0.5 * curiosity if threat != null and threat_d < 0.0 else 0.0
	var u_host: float = 0.9 if host != null and Combat.ready(o, "latch") else 0.0
	var u_friend: float = 0.6 if friend != null else 0.0
	var u_migrate: float = 0.7 if migrate_t > 0.0 and migrate_to != Vector2.INF else 0.0
	var u_kin: float = 0.0
	if kin != null and o.pos.distance_to(kin.pos) > 260.0:
		u_kin = 0.5
	var best: String = "wander"
	var bu: float = 0.14
	for pair in [["flee", u_flee], ["hunt", u_hunt], ["feed", u_feed], ["env", u_env], ["lure", u_lure], ["host", u_host], ["friend", u_friend], ["migrate", u_migrate], ["kin", u_kin]]:
		if float(pair[1]) > bu:
			bu = pair[1]
			best = pair[0]
	if tags.has("ambush") and best == "wander" and prey == null:
		best = "lurk"
	if best == "hunt" and not o.is_boss:
		# a hunter that cannot close the distance tires and lets its prey go; small prey is worth less effort
		if prey.id != chase_id:
			chase_id = prey.id
			chase_t = 0.0
		elif sim.time - prey.last_hit_t < 1.0 and prey.last_hit_by == o.id:
			chase_t = 0.0
		else:
			chase_t += interval
		var worth: float = clampf(float(prey.stats["mass"]) / maxf(float(st["mass"]), 0.5), 0.0, 1.0)
		var patience: float = (Content.b("chase_patience", 3.0) + Content.b("chase_patience_size", 6.0) * worth) * float(sim.diff["aggression"])
		if is_bot:
			patience *= 2.0
		if chase_t > patience:
			bored_of = prey.id
			bored_until = sim.time + Content.b("chase_rest", 9.0)
			winded_until = sim.time + Content.b("chase_winded", 4.0)
			chase_id = -1
			chase_t = 0.0
			best = "feed" if food_pos != Vector2.INF else "wander"
			wander = (o.pos - prey.pos).angle()
	elif best != "hunt":
		chase_id = -1
		chase_t = 0.0
	state = best
	var mv := Vector2.ZERO
	var use_p: float = float(sim.diff["ability_use"])
	match best:
		"flee":
			var away: Vector2 = (o.pos - threat.pos).normalized()
			mv = (away + away.orthogonal() * sin(sim.time * 1.3 + o.id) * 0.35).normalized()
			if sim.rng.randf() < use_p:
				var close: bool = o.pos.distance_to(threat.pos) < o.radius + threat.radius + 110.0
				if close:
					_try(sim, o, "burst")
					_try(sim, o, "jet")
					_try(sim, o, "toxin_cloud")
					if o.pos.distance_to(threat.pos) < o.radius + threat.radius + 50.0:
						_try(sim, o, "discharge")
				elif o.abilities.has("camouflage") and not o.effects.has("camo"):
					_try(sim, o, "camouflage")
		"hunt":
			var to: Vector2 = prey.pos + prey.vel * 0.35 * skill - o.pos
			var dist2: float = to.length() - o.radius - prey.radius
			mv = to.normalized()
			target = prey.id
			if sim.rng.randf() < use_p:
				if dist2 < 190.0 and dist2 > 40.0:
					_try(sim, o, "burst")
					if absf(angle_difference(o.rot, to.angle())) < 0.5:
						_try(sim, o, "jet")
					_try(sim, o, "suction")
				if dist2 < 70.0:
					_try(sim, o, "discharge")
					_try(sim, o, "toxin_cloud")
		"feed":
			mv = (food_pos - o.pos).normalized()
			if o.effects.has("camo"):
				_try(sim, o, "camouflage")
		"env":
			mv = _escape_dir(sim, o)
		"lure":
			mv = (threat.pos - o.pos).normalized() * 0.7
		"host":
			mv = (host.pos - o.pos).normalized()
			if o.pos.distance_to(host.pos) < o.radius + host.radius + 60.0:
				_try(sim, o, "latch")
			elif o.pos.distance_to(host.pos) < 220.0:
				_try(sim, o, "burst")
		"friend":
			var fd: float = o.pos.distance_to(friend.pos) - o.radius - friend.radius
			mv = (friend.pos - o.pos).normalized() * (1.0 if fd > 70.0 else 0.0)
			if fd < 150.0 and (friend.hp_cache < 0.85 or o.hp_cache < 0.7):
				_try(sim, o, "mend")
		"migrate":
			mv = (migrate_to - o.pos).normalized()
			if o.pos.distance_squared_to(migrate_to) < 150.0 * 150.0:
				migrate_t = 0.0
		"kin":
			mv = (kin.pos - o.pos).normalized()
		"lurk":
			mv = Vector2.ZERO
			if o.abilities.has("camouflage") and not o.effects.has("camo") and e_frac > 0.45:
				_try(sim, o, "camouflage")
		_:
			wander += sim.rng.randf_range(-0.6, 0.6) * (0.5 + curiosity)
			var sp: float = 0.25 if tags.has("sessile") else (0.45 + 0.4 * curiosity)
			if e_frac < 0.3:
				sp *= 0.6
			mv = Vector2.from_angle(wander) * sp
			if flock_n > 0 and social > 0.0:
				mv = (mv + (flock / float(flock_n) - o.pos).normalized() * 0.35 * social).limit_length(1.0)
			if kin != null:
				mv = (mv + (kin.pos - o.pos).normalized() * 0.3).limit_length(1.0)
	# stay inside the world
	var margin: float = 140.0
	if o.pos.x < margin:
		mv.x += 0.8
		wander = 0.0
	elif o.pos.x > sim.size - margin:
		mv.x -= 0.8
		wander = PI
	if o.pos.y < margin:
		mv.y += 0.8
		wander = PI * 0.5
	elif o.pos.y > sim.size - margin:
		mv.y -= 0.8
		wander = -PI * 0.5
	# steer around visible virus particles when skilled enough
	if skill > 0.7 and not sim.viruses.is_empty() and float(st["immunity"]) < 0.6 and (o.id + sim.tick) % 3 == 0:
		for v in sim.viruses:
			var vp := Vector2(v["x"], v["y"])
			var vd2: float = vp.distance_squared_to(o.pos)
			if vd2 < pow(o.radius + 70.0, 2.0):
				mv = (mv + (o.pos - vp).normalized() * 0.9).limit_length(1.0)
				break
	o.input_move = mv.limit_length(1.0)
	# --- reactions that are independent of movement
	if o.infected_cells() > 0 and o.abilities.has("shed") and sim.rng.randf() < use_p:
		for c in o.cells:
			if c.infection_level() == 2 and c.type != "core":
				_try(sim, o, "shed")
				break
	if o.hp_cache < 0.6 and o.abilities.has("mend"):
		_try(sim, o, "mend")
	if grow_t >= 1.0:
		grow_t = 0.0
		_grow(sim, o)


func _think_attached(sim: Sim, o: Organism) -> void:
	o.input_move = Vector2.ZERO
	var host: Organism = sim.orgs.get(o.attach_to)
	if host == null:
		return
	var full: bool = o.energy > float(o.stats["energy_cap"]) * 0.97 and o.biomass > float(o.stats["biomass_cap"]) * 0.9
	if o.hp_cache < 0.35 or (full and sim.rng.randf() < 0.05) or host.hp_cache < 0.12:
		Combat.use_ability(sim, o, "latch")
	grow_t += 0.3
	if grow_t >= 1.0:
		grow_t = 0.0
		_grow(sim, o)


func _try(sim: Sim, o: Organism, aid: String) -> bool:
	if not o.abilities.has(aid):
		return false
	if aid == "burst" and o.energy < float(o.stats["energy_cap"]) * 0.25:
		return false
	return Combat.use_ability(sim, o, aid)


## Picks a direction toward more tolerable water by probing the surroundings.
func _escape_dir(sim: Sim, o: Organism) -> Vector2:
	if hold_t > 0.0 and migrate_to != Vector2.INF:
		return (migrate_to - o.pos).normalized()
	var best_dir := Vector2.from_angle(wander)
	var best_s: float = -1e9
	var prefs: Dictionary = prof.get("biomes", {})
	for i in 8:
		var dir: Vector2 = Vector2.from_angle(TAU * i / 8.0 + sim.rng.randf() * 0.3)
		var p: Vector2 = o.pos + dir * 420.0
		if p.x < 60.0 or p.y < 60.0 or p.x > sim.size - 60.0 or p.y > sim.size - 60.0:
			continue
		var env: Dictionary = sim.map.sample(p, sim.time, sim.eco.zones)
		var s: float = float(prefs.get(env["biome"], 0.3 if is_bot or prefs.is_empty() else 0.0))
		s -= float(env["collapse"]) * 3.0 + float(env["toxic"]) * (1.0 - float(o.stats["toxin_res"]))
		s -= maxf(float(env["temp"]) - Content.b("temp_ok_high") - float(o.stats["heat_tol"]), 0.0) * 8.0
		if not o.flags.has("anaerobic") and float(env["oxygen"]) < Content.b("oxygen_ok"):
			s -= 1.0
		if s > best_s:
			best_s = s
			best_dir = dir
	migrate_to = o.pos + best_dir * 420.0
	hold_t = 2.5
	return best_dir


## Evolution decisions: choose mutations, grow the body plan, reproduce.
func _grow(sim: Sim, o: Organism) -> void:
	Evolution.update_offers(o)
	if not o.offers.is_empty():
		var pick: String = ""
		# work down the wish list: a wished trait deeper in the DNA tree is reached through its parents
		for w in wish:
			var step: String = Evolution.step_toward(o, w)
			if step != "" and o.offers.has(step):
				pick = step
				break
		if pick == "":
			# take an off-plan trait only when sitting on plenty of DNA
			if wish.is_empty() or o.dna > Evolution.threshold(o) * 1.6:
				pick = o.offers[sim.rng.randi() % o.offers.size()]
		if pick != "":
			sim.req_evolve(o.id, pick)
	if o.cells.size() < mini(max_cells, Evolution.max_cells(o)) and o.div_cd <= 0.0 and not o.starving:
		var next: String = _next_cell(o)
		if next != "" and o.biomass >= Evolution.div_cost(o, next) + 3.0:
			sim.req_divide(o.id, next, Vector2i.ZERO, true)
	elif o.cells.size() >= mini(max_cells, Evolution.max_cells(o)) or tags.has("breeder"):
		if (tags.has("breeder") or tags.has("swarm") or is_bot) and sim.can_reproduce(o) == "":
			if is_bot or sim.eco.can_breed(sim, o.species):
				sim.req_reproduce(o.id)


func _next_cell(o: Organism) -> String:
	var need: Dictionary = {}
	for t in plan:
		need[t] = int(need.get(t, 0)) + 1
		if int(o.type_counts.get(t, 0)) < int(need[t]):
			if Evolution.unlocked(o, t) and (t != "core" or o.flags.has("distributed_vital")):
				return t
	if plan.is_empty():
		return "structural"
	# plan complete or blocked: fill with whatever the plan uses that is unlocked
	for t in plan:
		if Evolution.unlocked(o, t) and t != "core":
			return t
	return "structural"
