extends TestCase
## Snapshot codec, world mirror and replay format.


func _world(seed_v: int = 5) -> Array:
	var sim := Sim.new()
	sim.setup("solo", seed_v, {"size": 3200, "organisms": 40})
	var mode: GameMode = GameMode.create("solo", sim, {})
	var me: Organism = mode.add_player(0, "Tester", null)
	return [sim, mode, me]


func test_mirror_reproduces_visible_world() -> void:
	var w: Array = _world()
	var sim: Sim = w[0]
	var mode: GameMode = w[1]
	var v := Snapshot.Viewer.new()
	var m := Snapshot.Mirror.new()
	m.setup("solo", sim.seed, sim.size)
	var total: int = 0
	var frames: int = 0
	for i in 300:
		sim.step()
		mode.step()
		var ev: Array = sim.drain_events()
		if i % 3 == 0 or i == 299:
			var me: Organism = mode.org_of(0)
			var c: Vector2 = me.pos if me != null else Vector2(1600, 1600)
			var bytes: PackedByteArray = Snapshot.encode(sim, v, c, 900.0, me, mode.state(), ev, 0)
			total += bytes.size()
			frames += 1
			ok(m.apply(bytes) != null, "snapshot %d applies" % i)
	var me2: Organism = mode.org_of(0)
	ok(me2 != null, "player alive")
	var mm: Organism = m.me()
	ok(mm != null, "mirror has the player")
	if me2 == null or mm == null:
		return
	near(mm.pos.x, me2.pos.x, 0.2, "x")
	near(mm.pos.y, me2.pos.y, 0.2, "y")
	eq(mm.cells.size(), me2.cells.size(), "cell count")
	near(mm.energy, me2.energy, 0.01, "energy")
	near(mm.dna, me2.dna, 0.01, "dna")
	Evolution.update_offers(mm)
	Evolution.update_offers(me2)
	eq(mm.offers, me2.offers, "the mirror derives the same unlockable traits")
	eq(mm.genome.mutations, me2.genome.mutations, "mutations")
	near(float(mm.stats["speed"]), float(me2.stats["speed"]), 0.001, "derived stats match")
	# every organism in range exists in the mirror with the same structure
	var seen: int = 0
	for o in sim.query_orgs(me2.pos, 900.0):
		var mo: Organism = m.sim.orgs.get(o.id)
		ok(mo != null, "organism %d mirrored" % o.id)
		if mo != null:
			seen += 1
			eq(mo.cells.size(), o.cells.size(), "cells of %d" % o.id)
			near(mo.radius, o.radius, 0.01, "radius of %d" % o.id)
	gt(seen, 0, "something was in range")
	# food in range matches
	var srv: int = 0
	for fi in sim.food.query(me2.pos, 900.0):
		if Vector2(sim.food.px[fi], sim.food.py[fi]).distance_to(me2.pos) <= 900.0:
			srv += 1
	eq(m.food_map.size(), srv, "food count in range")
	print("    snapshot avg bytes: %d over %d frames" % [total / frames, frames])
	lt(total / frames, 6000, "average snapshot stays small")


func test_interest_management_hides_distant_and_camouflaged() -> void:
	var sim: Sim = empty_sim()
	var a: Organism = make_org(sim, [[0, 0, "core"]], [], Vector2(600, 600), 0)
	var far: Organism = make_org(sim, [[0, 0, "core"]], [], Vector2(2200, 2200), 1)
	var sneaky: Organism = make_org(sim, [[0, 0, "core"]], [], Vector2(900, 600), 2)
	a.team = 1
	sneaky.team = 2
	sneaky.effects["camo"] = 5.0
	regrid(sim)
	var v := Snapshot.Viewer.new()
	var m := Snapshot.Mirror.new()
	m.setup("sandbox", sim.seed, sim.size)
	ok(m.apply(Snapshot.encode(sim, v, a.pos, 700.0, a, {}, [], 0)) != null, "applies")
	ok(m.sim.orgs.has(a.id), "self present")
	ok(not m.sim.orgs.has(far.id), "distant organism is not sent")
	ok(not m.sim.orgs.has(sneaky.id), "camouflaged rival is not sent")
	sneaky.effects.erase("camo")
	ok(m.apply(Snapshot.encode(sim, v, a.pos, 700.0, a, {}, [], 0)) != null, "applies")
	ok(m.sim.orgs.has(sneaky.id), "revealed rival is sent")
	far.pos = Vector2(700, 700)
	regrid(sim)
	m.apply(Snapshot.encode(sim, v, a.pos, 700.0, a, {}, [], 0))
	ok(m.sim.orgs.has(far.id), "organism entering range appears")
	far.pos = Vector2(2200, 2200)
	regrid(sim)
	m.apply(Snapshot.encode(sim, v, a.pos, 700.0, a, {}, [], 0))
	ok(not m.sim.orgs.has(far.id), "organism leaving range is removed")


func test_malformed_snapshots_are_rejected_without_crashing() -> void:
	var w: Array = _world(9)
	var sim: Sim = w[0]
	var v := Snapshot.Viewer.new()
	var good: PackedByteArray = Snapshot.encode(sim, v, w[2].pos, 900.0, w[2], {}, [], 0)
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	var rejected: int = 0
	for i in 200:
		var m := Snapshot.Mirror.new()
		m.setup("solo", sim.seed, sim.size)
		var bad: PackedByteArray = good.duplicate()
		match i % 4:
			0:
				bad = bad.slice(0, rng.randi_range(0, bad.size() - 1))
			1:
				for _k in 12:
					bad[rng.randi_range(0, bad.size() - 1)] = rng.randi() & 255
			2:
				bad = PackedByteArray()
				for _k in rng.randi_range(1, 400):
					bad.append(rng.randi() & 255)
			3:
				bad[0] = 99
		if m.apply(bad) == null:
			rejected += 1
	gt(rejected, 100, "most corrupted snapshots are rejected (%d/200), none crash" % rejected)


func test_replay_roundtrip_and_seek() -> void:
	var w: Array = _world(11)
	var sim: Sim = w[0]
	var mode: GameMode = w[1]
	var rec := ReplayRecorder.new()
	rec.begin(sim, "solo")
	for i in 600:
		sim.step()
		mode.step()
		rec.capture(sim, mode.org_of(0), mode, sim.drain_events())
	gt(rec.frames.size(), 190, "frames recorded")
	var bytes: PackedByteArray = rec.to_bytes({"name": "Tester"})
	print("    replay 20 s: %d bytes (%d frames)" % [bytes.size(), rec.frames.size()])
	var err: Array = []
	var rs: ReplaySession = ReplaySession.open(bytes, err)
	ok(rs != null, "replay opens: %s" % str(err))
	if rs == null:
		return
	near(rs.length, 19.9, 0.3, "length")
	eq(String(rs.header["name"]), "Tester", "meta stored")
	for i in 120:
		rs.update(1.0 / 30.0)
	near(rs.t, 4.0, 0.05, "advanced 4 s")
	ok(rs.focus() != null, "focus organism present")
	ok(rs.seek(15.0), "seek forward")
	var p15: Vector2 = rs.focus().pos
	ok(rs.seek(2.0), "seek back")
	ok(rs.seek(15.0), "seek forward again")
	near(rs.focus().pos.x, p15.x, 0.01, "seeking is deterministic")
	rs.speed = 4.0
	for i in 200:
		rs.update(1.0 / 30.0)
	ok(not rs.playing, "stops at the end")
	eq(rs.error, "", "no error")


func test_replay_rejects_garbage() -> void:
	var err: Array = []
	ok(ReplaySession.open(PackedByteArray([1, 2, 3]), err) == null, "short")
	var junk := PackedByteArray()
	junk.append_array("ORPL".to_ascii_buffer())
	for i in 300:
		junk.append(i & 255)
	ok(ReplaySession.open(junk, err) == null, "junk body")
	ok(not ReplayRecorder.from_bytes("ORPLxxxxxxxxxxxxxxxxxxxxxxxxxxxx".to_ascii_buffer())["ok"], "bad header")


func _kinds(rec: ReplayRecorder) -> Array:
	var out: Array = []
	for h in rec.highlights:
		out.append(String(h["kind"]))
	return out


func test_highlights_are_detected_and_survive_the_file() -> void:
	var w: Array = _world(12)
	var sim: Sim = w[0]
	var mode: GameMode = w[1]
	var me: Organism = mode.org_of(0)
	var rec := ReplayRecorder.new()
	rec.begin(sim, "solo")
	for i in 60:
		sim.step()
		mode.step()
		rec.capture(sim, me, mode, sim.drain_events())
	eq(rec.highlights.size(), 0, "quiet play has no highlights")
	# synthetic events in the shape the simulation emits them
	rec.capture(sim, me, mode, [{"k": "die", "id": 9999, "by": me.id, "owner": 3, "boss": "", "cells": 6, "name": "Rival"}])
	rec.capture(sim, me, mode, [{"k": "die", "id": 9998, "by": me.id, "owner": -1, "boss": "", "cells": 1, "name": "Mote"}])
	rec.capture(sim, me, mode, [{"k": "stage", "id": me.id, "stage": 3}])
	rec.capture(sim, me, mode, [{"k": "mutate", "id": me.id, "m": "", "rarity": "rare"}, {"k": "mutate", "id": me.id, "m": "", "rarity": "common"}])
	rec.capture(sim, me, mode, [{"k": "boss_down"}, {"k": "bond", "id": me.id, "other": 77}])
	rec.capture(sim, me, mode, [{"k": "stage", "id": 424242, "stage": 4}])
	var kinds: Array = _kinds(rec)
	eq(kinds.count("kill"), 1, "killing a rival is a highlight, eating a mote is not")
	ok(kinds.has("stage") and kinds.has("mutation") and kinds.has("boss_down") and kinds.has("bond"), "stage, rare mutation, boss defeat and colony: %s" % str(kinds))
	eq(kinds.count("stage"), 1, "someone else's evolution is not my highlight")
	eq(kinds.count("mutation"), 1, "common mutations are not highlights")
	# narrow escape: nearly dead, then recovered
	me.hp_cache = 0.1
	for i in 6:
		sim.step()
		me.hp_cache = 0.1
		rec.capture(sim, me, mode, [])
	ok(not _kinds(rec).has("escape"), "still in danger")
	for i in 6:
		sim.step()
		me.hp_cache = 0.9
		rec.capture(sim, me, mode, [])
	ok(_kinds(rec).has("escape"), "recovering from near death is a narrow escape")
	for i in 60:
		sim.step()
		mode.step()
		rec.capture(sim, me, mode, sim.drain_events())
	var rs: ReplaySession = ReplaySession.open(rec.to_bytes({}), [])
	ok(rs != null, "replay opens")
	if rs == null:
		return
	gt(rs.highlights.size(), 4, "highlights are stored in the replay file")
	for h in rs.highlights:
		ok(float(h["t"]) >= 0.0 and float(h["t"]) <= rs.length, "highlight time inside the replay")
	ok(rs.seek(float(rs.highlights[0]["t"])), "a highlight can be jumped to")
