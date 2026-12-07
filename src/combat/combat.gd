class_name Combat
extends RefCounted
## Cell-level combat: contact attacks, damage resolution, active abilities, parasitism and colony bonds.


## Applies damage to one cell. Death of the cell is resolved by the simulation at the end of the tick.
static func damage(sim: Sim, target: Organism, cell: Cell, amount: float, kind: String, source: Organism) -> float:
	if amount <= 0.0 or cell.hp <= 0.0 or not target.alive:
		return 0.0
	if source != null and source.id != target.id and (target.effects.has("grace") or source.effects.has("grace")):
		return 0.0
	var st: Dictionary = target.stats
	var mul: float = 1.0
	match kind:
		"contact", "bite", "shock", "crush":
			var armor: float = float(st["armor"])
			if cell.type == "defensive":
				armor += float(st["self_armor"])
			if target.effects.has("shred"):
				armor -= 0.15
			if source != null:
				armor *= 1.0 - float(source.stats["armor_pierce"])
			mul *= 1.0 - clampf(armor, 0.0, 0.85)
			if kind == "bite" or kind == "crush":
				mul *= 1.0 - float(st["ram_res"])
		"engulf":
			mul *= 1.0 - float(st["ram_res"])
		"toxin":
			mul *= 1.0 - float(st["toxin_res"])
	var dealt: float = minf(amount * mul, cell.hp)
	if dealt <= 0.0:
		return 0.0
	cell.hp -= dealt
	cell.flash = 0.35
	target.last_hit_kind = kind
	target.count("dmg_taken", dealt)
	if source != null and source.id != target.id:
		target.last_hit_by = source.id
		target.last_hit_t = sim.time
		source.count("dmg_dealt", dealt)
		source.score += dealt * 0.15
		if target.effects.has("camo"):
			target.effects.erase("camo")
	elif kind != "starve":
		target.last_hit_t = sim.time
	if cell.hp <= 0.0:
		cell.hp = 0.0
		sim.mark_dirty(target)
		if source != null:
			source.count("cells_destroyed")
	if dealt > 1.5 and (target.owner >= 0 or (source != null and source.owner >= 0) or sim.is_near_viewer(cell.wpos)):
		sim.emit("hit", {"id": target.id, "x": cell.wpos.x, "y": cell.wpos.y, "dmg": dealt, "kind": kind, "by": source.id if source != null else -1})
	return dealt


## Pairwise interaction between two overlapping organisms.
static func interact(sim: Sim, a: Organism, b: Organism, dt: float) -> void:
	if a.attach_to == b.id or b.attach_to == a.id:
		return
	var enemy: bool = sim.hostile(a, b)
	var bonded: bool = a.bonds.has(b.id)
	var a_near: Array[Cell] = []
	var b_near: Array[Cell] = []
	for c in a.cells:
		var rr: float = b.radius + c.radius
		if c.hp > 0.0 and c.wpos.distance_squared_to(b.pos) < rr * rr:
			a_near.append(c)
	if a_near.is_empty():
		return
	for c in b.cells:
		var rr2: float = a.radius + c.radius
		if c.hp > 0.0 and c.wpos.distance_squared_to(a.pos) < rr2 * rr2:
			b_near.append(c)
	if b_near.is_empty():
		return
	var push := Vector2.ZERO
	var contacts: int = 0
	for ca in a_near:
		for cb in b_near:
			var d: Vector2 = ca.wpos - cb.wpos
			var rr3: float = ca.radius + cb.radius - 3.0
			var d2: float = d.length_squared()
			if d2 >= rr3 * rr3:
				continue
			var dist: float = sqrt(d2)
			var nrm: Vector2 = d / dist if dist > 0.001 else Vector2.RIGHT
			push += nrm * (rr3 - dist)
			contacts += 1
			if enemy:
				_strike(sim, a, ca, b, cb, dt)
				_strike(sim, b, cb, a, ca, dt)
				Infection.contact(sim, a, ca, b, cb, dt)
				Infection.contact(sim, b, cb, a, ca, dt)
	if contacts == 0:
		return
	if enemy:
		if a.effects.has("latch_window"):
			try_latch(sim, a, b)
		if b.effects.has("latch_window"):
			try_latch(sim, b, a)
		if a.flags.has("sticky"):
			b.effects["slow"] = maxf(b.effect("slow"), 0.8)
		if b.flags.has("sticky"):
			a.effects["slow"] = maxf(a.effect("slow"), 0.8)
	if bonded:
		return
	# positional separation weighted by mass
	push /= float(contacts)
	var ma: float = a.stats["mass"]
	var mb: float = b.stats["mass"]
	var k: float = 0.5 if enemy else 0.25
	if a.attach_to < 0:
		a.pos += push * k * (mb / (ma + mb))
		a.push += push * 2.0 * (mb / (ma + mb))
	if b.attach_to < 0:
		b.pos -= push * k * (ma / (ma + mb))
		b.push -= push * 2.0 * (ma / (ma + mb))
	# squash the touching cells for soft-body feedback
	if a_near.size() > 0 and a.cells.size() > 1:
		a_near[0].off_v += push.rotated(-a.rot) * 3.0
	if b_near.size() > 0 and b.cells.size() > 1:
		b_near[0].off_v -= push.rotated(-b.rot) * 3.0


## Wild plant eaters, grazers and decomposers do not swallow smaller organisms; players, match bots, bosses and meat eaters do.
static func _eats_meat(o: Organism) -> bool:
	if o.owner >= 0 or not (o.brain is Brain):
		return true
	var br: Brain = o.brain
	if br.is_bot:
		return true
	return (br.prof.get("diet", ["meat"]) as Array).has("meat")


## Cell `ca` of `a` attacks cell `cb` of `b` if it is able to.
static func _strike(sim: Sim, a: Organism, ca: Cell, b: Organism, cb: Cell, dt: float) -> void:
	var st: Dictionary = a.stats
	var dmg: float = 0.0
	var kind: String = "contact"
	if ca.type == "offensive":
		dmg = float(st["cell_contact"]) * dt
		if float(st["bite"]) > 0.0 and sim.time >= ca.bite_cd:
			ca.bite_cd = sim.time + 0.9
			dmg += float(st["bite"]) * float(st["contact_scale"])
			kind = "bite"
			if float(st["stun_touch"]) > 0.0 and not b.effects.has("stun_guard") and not b.is_boss:
				b.effects["stun"] = float(st["stun_touch"])
				b.effects["stun_guard"] = 4.0
	elif ca.type == "core" and float(st["core_contact"]) > 0.0:
		dmg = float(st["core_contact"]) * float(st["contact_scale"]) * dt
	var ratio: float = Content.b("engulf_mass_ratio")
	if (ca.type == "digestive" or ca.type == "core") and not b.is_boss and float(b.stats["mass"]) < float(st["mass"]) * ratio and _eats_meat(a):
		damage(sim, b, cb, Content.b("engulf_dps") * dt, "engulf", a)
	if dmg <= 0.0:
		return
	var crush: float = st["crush"]
	if crush > 0.0 and (cb.type == "defensive" or float(st["mass"]) > float(b.stats["mass"]) * 1.4):
		dmg *= 1.0 + crush
	if a.effects.has("camo"):
		dmg *= float(Content.abilities["camouflage"]["ambush_mul"])
		dmg += float(st["cell_contact"]) * 0.8
		a.effects.erase("camo")
		a.cooldowns["camouflage"] = float(Content.abilities["camouflage"]["cd"])
		a.count("ambushes")
		sim.emit("ambush", {"id": a.id, "x": ca.wpos.x, "y": ca.wpos.y})
	var dealt: float = damage(sim, b, cb, dmg, kind, a)
	if dealt <= 0.0:
		return
	if a.flags.has("acid"):
		b.effects["shred"] = 4.0
	var poison: float = st["poison"]
	if poison > 0.0 and float(b.stats["toxin_res"]) < 0.85:
		b.effects["poison"] = 4.0
		b.effects["poison_dps"] = poison
		b.effects["poison_src"] = a.id
	var thorns: float = b.stats["thorns"]
	if thorns > 0.0:
		damage(sim, a, ca, dealt * thorns + 0.25 * dt * 30.0 * thorns, "contact", b)


static func ready(o: Organism, aid: String) -> bool:
	if not o.abilities.has(aid) or o.cooldowns.has(aid) or o.effects.has("stun"):
		return false
	return o.energy >= float(Content.abilities[aid]["energy"])


static func use_ability(sim: Sim, o: Organism, aid: String) -> bool:
	if not Content.abilities.has(aid):
		return false
	var ad: Dictionary = Content.abilities[aid]
	if aid == "camouflage" and o.effects.has("camo"):
		o.effects.erase("camo")
		o.cooldowns[aid] = float(ad["cd"])
		return true
	if aid == "latch" and o.attach_to >= 0:
		detach(sim, o)
		o.cooldowns[aid] = float(ad["cd"])
		return true
	if not ready(o, aid):
		return false
	o.energy -= float(ad["energy"])
	o.cooldowns[aid] = float(ad["cd"])
	o.count("abilities_used")
	match aid:
		"burst":
			o.effects["burst"] = float(ad["duration"])
			_shake_parasites(sim, o, 0.5)
		"jet":
			var dir: Vector2 = o.input_move.normalized() if o.input_move.length_squared() > 0.05 else Vector2.from_angle(o.rot)
			o.push += dir * float(ad["impulse"]) / pow(float(o.stats["mass"]), 0.25)
			_shake_parasites(sim, o, 0.5)
		"discharge":
			var reach: float = o.radius + float(ad["radius"])
			for t in sim.query_orgs(o.pos, reach):
				if not sim.hostile(o, t):
					continue
				var hits: int = 0
				for c in t.cells:
					if hits < 5 and c.hp > 0.0 and c.wpos.distance_squared_to(o.pos) < pow(reach + c.radius, 2.0):
						damage(sim, t, c, float(ad["damage"]) / (1.0 + hits * 0.5), "shock", o)
						hits += 1
				if hits > 0 and not t.is_boss:
					t.effects["stun"] = float(ad["stun"])
				elif hits > 0:
					t.effects["slow"] = float(ad["stun"])
			_shake_parasites(sim, o, 1.0)
		"toxin_cloud":
			sim.clouds.append({"x": o.pos.x, "y": o.pos.y, "r": float(ad["radius"]) + o.radius * 0.5, "ttl": float(ad["duration"]),
				"dps": float(ad["dps"]) + float(o.stats["poison"]), "owner": o.id, "team": o.team, "lin": o.lineage})
		"suction":
			o.effects["suction"] = float(ad["duration"])
		"camouflage":
			o.effects["camo"] = 9999.0
			o.cooldowns.erase(aid)
		"latch":
			o.effects["latch_window"] = float(ad["window"])
		"shed":
			shed(sim, o, int(ad["max_cells"]))
		"mend":
			mend(sim, o, ad)
	sim.emit("ability", {"id": o.id, "a": aid, "x": o.pos.x, "y": o.pos.y, "r": o.radius})
	return true


static func suction(sim: Sim, o: Organism, d: float) -> void:
	var ad: Dictionary = Content.abilities["suction"]
	var reach: float = o.radius + float(ad["radius"])
	var pull: float = float(ad["pull"]) * d
	var mouth: Vector2 = o.pos + Vector2.from_angle(o.rot) * o.radius * 0.6
	var n: int = 0
	for i in sim.food.query(o.pos, reach).duplicate():
		var fp: Vector2 = sim.food.pos(i)
		var dv: Vector2 = mouth - fp
		var dist: float = dv.length()
		if dist < reach and dist > 4.0:
			sim.food.move(i, fp + dv / dist * minf(pull, dist))
			n += 1
			if n > 60:
				break
	for t in sim.query_orgs(o.pos, reach):
		if t.id == o.id or t.is_boss or t.flags.has("elastic") or t.attach_to >= 0:
			continue
		if float(t.stats["mass"]) < float(o.stats["mass"]) * 0.7:
			var dv2: Vector2 = mouth - t.pos
			t.pos += dv2.normalized() * minf(pull * 0.7, dv2.length())


static func try_latch(sim: Sim, p: Organism, host: Organism) -> void:
	if p.attach_to >= 0 or float(host.stats["mass"]) < float(p.stats["mass"]) * 1.2 or host.attach_to >= 0:
		return
	p.attach_to = host.id
	p.attach_off = (p.pos - host.pos).rotated(-host.rot).limit_length(host.radius + p.radius * 0.5)
	p.effects.erase("latch_window")
	p.count("latches")
	sim.emit("latch", {"id": p.id, "other": host.id, "x": p.pos.x, "y": p.pos.y})


static func parasite_drain(sim: Sim, p: Organism, host: Organism, d: float) -> void:
	var ad: Dictionary = Content.abilities["latch"]
	var be: float = minf(float(ad["drain_energy"]) * d, host.energy)
	var bb: float = minf(float(ad["drain_biomass"]) * d, host.biomass)
	host.energy -= be
	host.biomass -= bb
	p.energy = minf(p.energy + be * 0.9, float(p.stats["energy_cap"]))
	p.biomass = minf(p.biomass + bb * 0.9, float(p.stats["biomass_cap"]))
	p.dna += (be + bb) * 0.04
	p.score += (be + bb) * 0.2
	p.count("drained", be + bb)
	host.count("parasitized", d)
	if be + bb < 0.01 * d:
		# nothing left to drink: bite instead
		var c: Cell = host.cells[sim.rng.randi() % host.cells.size()]
		damage(sim, host, c, 3.0 * d, "contact", p)


static func detach(sim: Sim, p: Organism) -> void:
	var host: Organism = sim.orgs.get(p.attach_to)
	p.attach_to = -1
	if host != null:
		p.push += (p.pos - host.pos).normalized() * 140.0
	sim.emit("unlatch", {"id": p.id, "x": p.pos.x, "y": p.pos.y})


static func _shake_parasites(sim: Sim, host: Organism, chance: float) -> void:
	for t in sim.query_orgs(host.pos, host.radius + 60.0):
		if t.attach_to == host.id and sim.rng.randf() < chance:
			detach(sim, t)
			t.effects["stun"] = 0.8
			t.cooldowns["latch"] = 6.0


## Sacrificial shedding: drops infected / most damaged cells that can be removed without splitting the body.
static func shed(sim: Sim, o: Organism, max_cells: int) -> int:
	var dropped: int = 0
	for _n in max_cells:
		var best: Cell = null
		var best_score: float = 0.05
		for c in o.cells:
			if c.type == "core" or c.hp <= 0.0:
				continue
			var sc: float = (1.0 - c.hp / c.max_hp) + c.infection_level() * 2.0
			if sc <= best_score:
				continue
			var keys: Array = []
			for other in o.cells:
				if other != c and other.hp > 0.0:
					keys.append(other.h)
			if Hex.connected(keys):
				best = c
				best_score = sc
		if best == null:
			break
		var grp: Array = [best]
		var frag: Organism = sim._detach_group(o, grp, true)
		if frag != null:
			frag.push = (best.wpos - o.pos).normalized() * 120.0
		o.recalc()
		dropped += 1
	if dropped > 0:
		o.update_world()
		o.count("shed", dropped)
	return dropped


static func mend(sim: Sim, o: Organism, ad: Dictionary) -> void:
	var budget: float = minf(float(ad["biomass"]), o.biomass)
	o.biomass -= budget
	var heal_total: float = float(ad["heal"]) * (budget / float(ad["biomass"])) * (1.0 + 0.5 * float(o.type_counts.get("regenerative", 0)))
	var targets: Array[Organism] = [o]
	for t in sim.query_orgs(o.pos, o.radius + float(ad["radius"])):
		if t.id != o.id and not sim.hostile(o, t):
			targets.append(t)
		elif t.id != o.id and o.brain != null and o.brain.befriends(t):
			targets.append(t)
	for t in targets:
		var remaining: float = heal_total
		for c in t.cells:
			if remaining <= 0.0:
				break
			if c.hp < c.max_hp and c.hp > 0.0:
				var h: float = minf(c.max_hp - c.hp, remaining)
				c.hp += h
				remaining -= h
		var done: float = heal_total - remaining
		if done > 0.5:
			if t.id != o.id:
				o.count("ally_healed", done)
				o.score += done * 0.3
				o.dna += done * 0.03
			sim.emit("heal", {"id": t.id, "by": o.id, "x": t.pos.x, "y": t.pos.y, "amt": done})


## Elastic tether + resource equalisation between two consenting, bonded organisms.
static func bond_constraint(sim: Sim, a: Organism, b: Organism, dt: float) -> void:
	var d: Vector2 = b.pos - a.pos
	var dist: float = maxf(d.length(), 0.001)
	var want: float = a.radius + b.radius - 6.0
	var corr: Vector2 = d / dist * (dist - want)
	if dist > want + 260.0:
		a.bonds.erase(b.id)
		b.bonds.erase(a.id)
		sim.emit("unbond", {"id": a.id, "x": a.pos.x, "y": a.pos.y})
		return
	var ma: float = a.stats["mass"]
	var mb: float = b.stats["mass"]
	var k: float = minf(8.0 * dt, 1.0)
	a.pos += corr * k * (mb / (ma + mb))
	b.pos -= corr * k * (ma / (ma + mb))
	var avg: Vector2 = (a.vel * ma + b.vel * mb) / (ma + mb)
	a.vel = a.vel.lerp(avg, 2.0 * dt)
	b.vel = b.vel.lerp(avg, 2.0 * dt)
	# shared metabolism: energy fractions drift together
	var fa: float = a.energy / float(a.stats["energy_cap"])
	var fb: float = b.energy / float(b.stats["energy_cap"])
	var rate: float = (1.5 + 2.5 * minf(float(a.stats["share"]) + float(b.stats["share"]), 1.0)) * dt
	var flow: float = clampf((fa - fb) * 10.0, -rate, rate)
	if flow > 0.0:
		flow = minf(flow, a.energy)
	else:
		flow = -minf(-flow, b.energy)
	a.energy -= flow
	b.energy = minf(b.energy + flow, float(b.stats["energy_cap"]))
	a.energy = minf(a.energy, float(a.stats["energy_cap"]))
	a.count("ally_time", dt)
	b.count("ally_time", dt)
	if a.flags.has("symbiotic") or b.flags.has("symbiotic"):
		a.count("symbiosis_time", dt)
		b.count("symbiosis_time", dt)
