class_name Snapshot
extends RefCounted
## Binary world-state serialisation shared by the network protocol and the replay format.
## Encoding is per viewer (interest management) and delta-compressed against what that viewer was
## last sent. The transport is reliable and ordered, so no acknowledgements are needed: a snapshot
## that is skipped (backpressure) is simply never encoded and the viewer baseline stays valid.

const VERSION: int = 1
const POS: float = 8.0          # position quantisation (1/8 px)
const GLOBAL_EVENTS: Array = ["announce", "env_warn", "env_start", "env_end", "match_end", "eliminated", "collapse", "collapse_warn", "boss_spawn", "boss_down", "inherit", "respawn"]

const FX_BITS: Dictionary = {"camo": 1, "burst": 2, "stun": 4, "slow": 8, "poison": 16, "suction": 32, "shred": 128, "latch_window": 1024, "grace": 2048}

static var _mut_by_hash: Dictionary = {}
static var _ability_ids: Array = []
static var _event_ids: Array = []


## Per-viewer encoder baseline.
class Viewer:
	extends RefCounted
	var orgs: Dictionary = {}      # id -> {sv, cs: PackedByteArray, dyn: int}
	var food: Dictionary = {}      # server food index -> generation
	var reset: bool = true         # next snapshot is a keyframe (full state)
	var count: int = 0


static func _tables() -> void:
	if not _mut_by_hash.is_empty():
		return
	Content.ensure()
	for m in Content.mutation_ids:
		_mut_by_hash[Genome.fnv16(m)] = m
	_ability_ids = Content.abilities.keys()
	_event_ids = Content.events.keys()


static func _q(v: float) -> int:
	return clampi(int(round(v * POS)), 0, 65535)


static func _put_str(b: StreamPeerBuffer, s: String) -> void:
	var raw: PackedByteArray = s.left(40).to_utf8_buffer()
	b.put_u8(raw.size())
	b.put_data(raw)


static func _get_str(b: StreamPeerBuffer) -> String:
	var n: int = b.get_u8()
	if n == 0:
		return ""
	var res: Array = b.get_data(n)
	return (res[1] as PackedByteArray).get_string_from_utf8()


static func _fx_bits(o: Organism) -> int:
	var bits: int = 0
	for k in FX_BITS:
		if o.effects.has(k):
			bits |= int(FX_BITS[k])
	if o.starving:
		bits |= 64
	if o.attach_to >= 0:
		bits |= 256
	if not o.bonds.is_empty():
		bits |= 512
	return bits


## True when `viewer` is allowed to know about `o` (hides camouflaged rivals: anti-cheat).
static func visible_to(sim: Sim, o: Organism, viewer: Organism) -> bool:
	if not o.effects.has("camo") or viewer == null or not sim.hostile(viewer, o):
		return true
	var d: float = viewer.pos.distance_to(o.pos) - viewer.radius - o.radius
	if d < 45.0:
		return true
	return viewer.flags.has("detect_motion") and d < float(viewer.stats["sense_f"])


static func encode(sim: Sim, v: Viewer, center: Vector2, radius: float, self_org: Organism, mode_state: Dictionary, events: Array, my_slot: int = -1) -> PackedByteArray:
	_tables()
	var b := StreamPeerBuffer.new()
	b.put_u8(VERSION)
	b.put_u32(sim.tick)
	b.put_float(sim.time)
	b.put_u8(1 if v.reset else 0)
	b.put_32(self_org.id if self_org != null else -1)
	if v.reset:
		v.orgs.clear()
		v.food.clear()
		v.reset = false
	v.count += 1
	# ---- organisms in the area of interest
	var vis: Dictionary = {}
	for o in sim.query_orgs(center, radius):
		if visible_to(sim, o, self_org):
			vis[o.id] = o
	if self_org != null and self_org.alive:
		vis[self_org.id] = self_org
		for bid in self_org.bonds:
			var bo: Organism = sim.orgs.get(bid)
			if bo != null:
				vis[bid] = bo
		if self_org.attach_to >= 0 and sim.orgs.has(self_org.attach_to):
			vis[self_org.attach_to] = sim.orgs[self_org.attach_to]
	var removed: Array = []
	for id in v.orgs:
		if not vis.has(id):
			removed.append(id)
	b.put_u16(removed.size())
	for id in removed:
		b.put_u32(id)
		v.orgs.erase(id)
	b.put_u16(vis.size())
	for o in vis.values():
		var st = v.orgs.get(o.id)
		var is_self: bool = self_org != null and o.id == self_org.id
		var cs := PackedByteArray()
		cs.resize(o.cells.size())
		for i in o.cells.size():
			var c: Cell = o.cells[i]
			cs[i] = clampi(int(ceil(c.hp / maxf(c.max_hp, 0.01) * 63.0)), 0, 63) | (c.infection_level() << 6)
		var fx: int = _fx_bits(o)
		var qx: int = _q(o.pos.x)
		var qy: int = _q(o.pos.y)
		var qr: int = int(fposmod(o.rot, TAU) / TAU * 65535.0)
		var dyn: int = qx | (qy << 16) | (qr << 32) | (fx << 48)
		var mask: int = 0
		if st == null or int(st["sv"]) != o.struct_ver:
			mask |= 1
		if st == null or int(st["dyn"]) != dyn:
			mask |= 2
		if is_self:
			mask |= 4
		if st == null or (mask & 1) != 0 or st["cs"] != cs:
			mask |= 8
		b.put_u32(o.id)
		b.put_u8(mask)
		if mask & 1:
			b.put_16(o.owner)
			b.put_u8(o.team)
			b.put_u8((1 if o.is_boss else 0) | (2 if o.brain is Brain and (o.brain as Brain).is_bot else 0) | (4 if is_self else 0))
			b.put_u32(o.lineage)
			_put_str(b, o.name)
			_put_str(b, o.species)
			_put_str(b, o.boss_id)
			b.put_u8(int(round(o.genome.hue * 255.0)))
			b.put_u16(o.genome.seed & 0xFFFF)
			b.put_u8(o.scars)
			b.put_u8(o.genome.mutations.size())
			for m in o.genome.mutations:
				b.put_u16(Genome.fnv16(m))
			b.put_u8(o.cells.size())
			for c in o.cells:
				b.put_8(c.h.x)
				b.put_8(c.h.y)
				b.put_u8(Content.cell_ids.find(c.type))
			if is_self:
				b.put_u8(o.genome.cells.size())
				for bc in o.genome.cells:
					b.put_8(int(bc[0]))
					b.put_8(int(bc[1]))
					b.put_u8(Content.cell_ids.find(bc[2]))
				b.put_u8(o.genome.loadout.size())
				for a in o.genome.loadout:
					b.put_u8(_ability_ids.find(a))
		if mask & 2:
			b.put_u16(qx)
			b.put_u16(qy)
			b.put_u16(qr)
			b.put_16(clampi(int(o.vel.x * 4.0), -32000, 32000))
			b.put_16(clampi(int(o.vel.y * 4.0), -32000, 32000))
			b.put_u16(fx)
			if fx & 256:
				b.put_32(o.attach_to)
			if fx & 512:
				b.put_u8(o.bonds.size())
				for bid in o.bonds:
					b.put_32(bid)
		if mask & 8:
			b.put_data(cs)
		if mask & 4:
			b.put_float(o.energy)
			b.put_float(o.biomass)
			b.put_float(o.dna)
			b.put_float(o.score)
			b.put_u8(clampi(int(o.stress * 255.0), 0, 255))
			b.put_float(maxf(o.div_cd, 0.0))
			b.put_float(maxf(o.repro_cd, 0.0))
			b.put_u8(o.cooldowns.size())
			for a in o.cooldowns:
				b.put_u8(_ability_ids.find(a))
				b.put_float(float(o.cooldowns[a]))
			b.put_u8(o.offers.size())
			for m in o.offers:
				b.put_u16(Genome.fnv16(m))
			b.put_u8(o.immune_memory.size())
			for vid in o.immune_memory:
				b.put_u8(Content.virus_ids.find(vid))
			b.put_u8(o.missing.size())
			for hx in o.missing:
				b.put_8(hx.x)
				b.put_8(hx.y)
		v.orgs[o.id] = {"sv": o.struct_ver, "cs": cs, "dyn": dyn}
	# ---- food delta
	var f: FoodField = sim.food
	var seen: Dictionary = {}
	var added: Array = []
	var r2: float = radius * radius
	for i in f.query(center, radius):
		var dx: float = f.px[i] - center.x
		var dy: float = f.py[i] - center.y
		if dx * dx + dy * dy > r2:
			continue
		seen[i] = true
		if int(v.food.get(i, -1)) != f.gen[i]:
			added.append(i)
			v.food[i] = f.gen[i]
	var gone: Array = []
	for i in v.food:
		if not seen.has(i):
			gone.append(i)
	b.put_u16(gone.size())
	for i in gone:
		b.put_u16(i)
		v.food.erase(i)
	b.put_u16(added.size())
	for i in added:
		b.put_u16(i)
		b.put_u8(f.type[i])
		b.put_u16(_q(f.px[i]))
		b.put_u16(_q(f.py[i]))
	# ---- viruses, clouds, zones, biome collapse (small, sent whole)
	var vl: Array = []
	for vr in sim.viruses:
		if vl.size() < 80 and Vector2(vr["x"], vr["y"]).distance_squared_to(center) < r2:
			vl.append(vr)
	b.put_u8(vl.size())
	for vr in vl:
		b.put_u8(Content.virus_ids.find(vr["v"]))
		b.put_u16(_q(vr["x"]))
		b.put_u16(_q(vr["y"]))
	var cl: Array = []
	for c in sim.clouds:
		if cl.size() < 30 and Vector2(c["x"], c["y"]).distance_squared_to(center) < r2 * 1.5:
			cl.append(c)
	b.put_u8(cl.size())
	for c in cl:
		b.put_u16(_q(c["x"]))
		b.put_u16(_q(c["y"]))
		b.put_u16(int(c["r"]))
		b.put_u8(clampi(int(float(c["ttl"]) * 20.0), 0, 255))
	b.put_u8(sim.eco.zones.size())
	for z in sim.eco.zones:
		b.put_u8(_event_ids.find(z["id"]))
		b.put_u16(_q(z["x"]))
		b.put_u16(_q(z["y"]))
		b.put_u16(int(z["r"]))
		b.put_float(float(z["t"]))
		b.put_float(float(z["a"]))
		b.put_u8(1 if z["active"] else 0)
	for bid in Content.biome_ids:
		b.put_u8(clampi(int(float(sim.map.collapsed.get(bid, 0.0)) * 255.0), 0, 255))
	# ---- events relevant to this viewer
	var ev: Array = []
	var er2: float = pow(radius + 150.0, 2.0)
	for e in events:
		if ev.size() >= 120:
			break
		if e.has("slot") and int(e["slot"]) >= 0 and int(e["slot"]) != my_slot and not GLOBAL_EVENTS.has(e["k"]):
			continue
		if GLOBAL_EVENTS.has(e["k"]) or (e.has("slot") and int(e["slot"]) == my_slot):
			ev.append(e)
		elif e.has("x") and Vector2(e["x"], e["y"]).distance_squared_to(center) < er2:
			ev.append(e)
		elif self_org != null and int(e.get("id", -1)) == self_org.id:
			ev.append(e)
	b.put_var(ev)
	# ---- mode state: twice a second is plenty (clients count timers down locally)
	if v.count % 5 == 1 or bool(mode_state.get("finished", false)):
		b.put_u8(1)
		b.put_var(mode_state)
	else:
		b.put_u8(0)
	return b.data_array


## Client-side world mirror: a non-stepping Sim whose contents are driven by snapshots.
class Mirror:
	extends RefCounted
	var sim: Sim
	var food_map: Dictionary = {}   # server index -> local index
	var self_id: int = -1
	var mode_state: Dictionary = {}
	var leaderboard: Array = []
	var bots: Dictionary = {}       # organism id -> true for AI stand-ins / bots
	var tick: int = 0
	var prev_time: float = 0.0
	var time: float = 0.0
	var applied: int = 0

	func setup(mode: String, seed_v: int, size: float) -> void:
		sim = Sim.new()
		sim.setup(mode, seed_v, {"populate": false, "events": false, "size": size})

	func me() -> Organism:
		var o: Organism = sim.orgs.get(self_id)
		return o if o != null and o.alive else null

	func _clear() -> void:
		sim.orgs.clear()
		sim.list.clear()
		for i in sim.food.px.size():
			if sim.food.alive[i] == 1:
				sim.food.remove(i)
		food_map.clear()

	## Applies one snapshot. Returns the events it carried, or null if the data is malformed.
	func apply(bytes: PackedByteArray) -> Variant:
		Snapshot._tables()
		if bytes.size() < 16 or bytes.size() > 262144:
			return null
		var b := StreamPeerBuffer.new()
		b.data_array = bytes
		if b.get_u8() != Snapshot.VERSION:
			return null
		tick = b.get_u32()
		prev_time = time
		time = b.get_float()
		sim.tick = tick
		sim.time = time
		if b.get_u8() == 1:
			_clear()
		self_id = b.get_32()
		var n_removed: int = b.get_u16()
		if n_removed > 4000:
			return null
		for _i in n_removed:
			var rid: int = b.get_u32()
			var ro: Organism = sim.orgs.get(rid)
			if ro != null:
				ro.alive = false
				sim.orgs.erase(rid)
		var n_org: int = b.get_u16()
		if n_org > 4000:
			return null
		var touched: Dictionary = {}
		for _i in n_org:
			var id: int = b.get_u32()
			var mask: int = b.get_u8()
			var o: Organism = sim.orgs.get(id)
			var fresh: bool = o == null
			if fresh and (mask & 1) == 0:
				return null
			if mask & 1:
				if fresh:
					o = Organism.new()
					o.id = id
					o.genome = Genome.new()
					sim.orgs[id] = o
				o.owner = b.get_16()
				o.team = b.get_u8()
				var bits: int = b.get_u8()
				o.is_boss = (bits & 1) != 0
				if bits & 2:
					bots[id] = true
				else:
					bots.erase(id)
				o.lineage = b.get_u32()
				o.name = Snapshot._get_str(b)
				o.species = Snapshot._get_str(b)
				o.boss_id = Snapshot._get_str(b)
				o.genome.hue = b.get_u8() / 255.0
				o.genome.seed = b.get_u16()
				o.scars = b.get_u8()
				o.genome.mutations = []
				for _m in b.get_u8():
					var mh: int = b.get_u16()
					if Snapshot._mut_by_hash.has(mh):
						o.genome.mutations.append(Snapshot._mut_by_hash[mh])
				var old_off: Dictionary = {}
				for c in o.cells:
					old_off[c.h] = c
				o.cells.clear()
				o.cell_map.clear()
				var living: Array = []
				for _c in b.get_u8():
					var hq: int = b.get_8()
					var hr: int = b.get_8()
					var ti: int = b.get_u8()
					if ti >= Content.cell_ids.size() or o.cell_map.has(Vector2i(hq, hr)):
						return null
					var nc: Cell = o._make_cell(Vector2i(hq, hr), Content.cell_ids[ti])
					var prev: Cell = old_off.get(nc.h)
					if prev != null:
						nc.off = prev.off
						nc.off_v = prev.off_v
						nc.age = prev.age
					living.append([hq, hr, Content.cell_ids[ti]])
				o.genome.cells = living
				if bits & 4:
					var bp: Array = []
					for _c in b.get_u8():
						var bq: int = b.get_8()
						var br: int = b.get_8()
						var bt: int = b.get_u8()
						if bt < Content.cell_ids.size():
							bp.append([bq, br, Content.cell_ids[bt]])
					o.genome.cells = bp
					o.genome.loadout = []
					for _a in b.get_u8():
						var ai: int = b.get_u8()
						if ai < Snapshot._ability_ids.size():
							o.genome.loadout.append(Snapshot._ability_ids[ai])
				o.energy = 1e9
				o.biomass = 1e9
				o.recalc()
				o.energy = minf(float(o.stats["energy_cap"]), o.energy)
				for c in o.cells:
					c.hp = c.max_hp
			if mask & 2:
				var np := Vector2(b.get_u16() / Snapshot.POS, b.get_u16() / Snapshot.POS)
				var nr: float = b.get_u16() / 65535.0 * TAU
				o.ppos = np if fresh else o.pos
				o.prot = nr if fresh else o.rot
				o.pos = np
				o.rot = nr
				o.vel = Vector2(b.get_16() / 4.0, b.get_16() / 4.0)
				var fx: int = b.get_u16()
				for k in Snapshot.FX_BITS:
					if fx & int(Snapshot.FX_BITS[k]):
						o.effects[k] = 1.0
					else:
						o.effects.erase(k)
				o.starving = (fx & 64) != 0
				o.attach_to = b.get_32() if fx & 256 else -1
				o.bonds = []
				if fx & 512:
					for _k in b.get_u8():
						o.bonds.append(b.get_32())
			else:
				o.ppos = o.pos
				o.prot = o.rot
			if mask & 8:
				var hp_sum: float = 0.0
				var hp_max: float = 0.0
				for c in o.cells:
					var cb: int = b.get_u8()
					var nhp: float = c.max_hp * float(cb & 63) / 63.0
					if nhp < c.hp - 0.5 and not fresh and (mask & 1) == 0:
						c.flash = 0.35
					c.hp = nhp
					var lvl: int = cb >> 6
					c.inf = [] if lvl == 0 else [{"v": "", "phase": 1 if lvl == 2 else 0}]
					hp_sum += nhp
					hp_max += c.max_hp
				o.hp_cache = hp_sum / maxf(hp_max, 1.0)
			if mask & 4:
				o.energy = b.get_float()
				o.biomass = b.get_float()
				o.dna = b.get_float()
				o.score = b.get_float()
				o.stress = b.get_u8() / 255.0
				o.div_cd = b.get_float()
				o.repro_cd = b.get_float()
				o.cooldowns = {}
				for _k in b.get_u8():
					var ai2: int = b.get_u8()
					var rem: float = b.get_float()
					if ai2 < Snapshot._ability_ids.size():
						o.cooldowns[Snapshot._ability_ids[ai2]] = rem
				o.offers = []
				for _k in b.get_u8():
					var oh: int = b.get_u16()
					if Snapshot._mut_by_hash.has(oh):
						o.offers.append(Snapshot._mut_by_hash[oh])
				o.immune_memory = []
				for _k in b.get_u8():
					var vi: int = b.get_u8()
					if vi < Content.virus_ids.size():
						o.immune_memory.append(Content.virus_ids[vi])
				o.missing = {}
				for _k in b.get_u8():
					var mq: int = b.get_8()
					var mr: int = b.get_8()
					o.missing[Vector2i(mq, mr)] = 0.0
			o.alive = true
			o.update_world()
			touched[id] = true
		sim.list.clear()
		for oid in sim.orgs:
			var oo: Organism = sim.orgs[oid]
			sim.list.append(oo)
			if not touched.has(oid):
				oo.ppos = oo.pos
				oo.prot = oo.rot
		# food
		var f: FoodField = sim.food
		var n_gone: int = b.get_u16()
		for _i in n_gone:
			var si: int = b.get_u16()
			if food_map.has(si):
				f.remove(int(food_map[si]))
				food_map.erase(si)
		var n_add: int = b.get_u16()
		for _i in n_add:
			var si2: int = b.get_u16()
			var ft: int = b.get_u8()
			var fp := Vector2(b.get_u16() / Snapshot.POS, b.get_u16() / Snapshot.POS)
			if food_map.has(si2):
				f.remove(int(food_map[si2]))
			if ft < Content.foods.size():
				var li: int = f.spawn(ft, fp, true)
				if li >= 0:
					food_map[si2] = li
		sim.viruses = []
		for _i in b.get_u8():
			var vi2: int = b.get_u8()
			var vx: float = b.get_u16() / Snapshot.POS
			var vy: float = b.get_u16() / Snapshot.POS
			if vi2 < Content.virus_ids.size():
				sim.viruses.append({"v": Content.virus_ids[vi2], "x": vx, "y": vy, "vx": 0.0, "vy": 0.0, "ttl": 5.0, "s": ""})
		sim.clouds = []
		for _i in b.get_u8():
			var cx: float = b.get_u16() / Snapshot.POS
			var cy: float = b.get_u16() / Snapshot.POS
			var cr: float = float(b.get_u16())
			sim.clouds.append({"x": cx, "y": cy, "r": cr, "ttl": b.get_u8() / 20.0, "dps": 0.0, "owner": -1, "team": 0, "lin": -1})
		sim.eco.zones = []
		for _i in b.get_u8():
			var ei: int = b.get_u8()
			var zx: float = b.get_u16() / Snapshot.POS
			var zy: float = b.get_u16() / Snapshot.POS
			var zr: float = float(b.get_u16())
			var zt: float = b.get_float()
			var za: float = b.get_float()
			var zact: bool = b.get_u8() == 1
			if ei < Snapshot._event_ids.size():
				var eid: String = Snapshot._event_ids[ei]
				sim.eco.zones.append({"id": eid, "x": zx, "y": zy, "r": zr, "t": zt, "a": za, "active": zact, "dur": float(Content.events[eid]["duration"]), "fx": Content.events[eid]["fx"], "acc": 0.0})
		for bid in Content.biome_ids:
			var lv: float = b.get_u8() / 255.0
			if lv > 0.0:
				sim.map.collapsed[bid] = lv
			else:
				sim.map.collapsed.erase(bid)
		var ev: Variant = b.get_var()
		if not (ev is Array):
			return null
		if b.get_u8() == 1:
			var ms: Variant = b.get_var()
			if ms is Dictionary:
				if ms.has("lb"):
					if ms["lb"] is Array:
						leaderboard = ms["lb"]
					ms.erase("lb")
				elif mode_state.has("lb"):
					pass
				mode_state = ms
		applied += 1
		var out: Array = []
		for e in ev:
			if e is Dictionary and e.has("k"):
				out.append(e)
		return out
