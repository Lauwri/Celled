extends TestCase
## Profile, Daily, achievements/cosmetics data, PaymentProvider.

var saved_root: String = ""
var tmp: String = ""


func before_each() -> void:
	Content.ensure()
	saved_root = Store.root
	tmp = "user://test_tmp_%d_%d/" % [Time.get_ticks_usec(), randi()]
	Store.root = tmp
	Settings.values = {}
	Settings.listeners = []
	Settings.load()
	Profile.load("default")


func after_each() -> void:
	DirAccess.make_dir_recursive_absolute(tmp)
	Store.root = tmp
	Store.delete_dir("")
	Store.root = saved_root
	Settings.values = {}
	Profile.data = {}
	Profile.current = ""
	Profile.load_error = ""


func _code(mutations: Array = [], seed_v: int = 7) -> String:
	var g := Genome.new()
	g.cells = [[0, 0, "core"], [1, 0, "digestive"]]
	g.mutations = mutations.duplicate()
	g.seed = seed_v
	g.hue = 0.3
	return g.encode()


func _run(over: Dictionary = {}) -> Dictionary:
	var r := {
		"mode": "solo", "outcome": "defeat", "placement": 0, "participants": 1, "score": 500, "time_alive": 100.0,
		"max_cells": 3, "max_stage": 2, "mutations": ["flagella"], "cell_types": ["core", "digestive"],
		"biomes": ["sunlit"], "counters": {"eaten": 20, "kills": 2, "divisions": 2}, "species": "Protocyta simplex",
		"genome": "", "discovered": ["driftgrazer"], "difficulty": "normal", "permadeath": false, "daily_id": "", "date": "2026-01-05",
	}
	for k in over.keys():
		r[k] = over[k]
	return r


# ---- data validation ---------------------------------------------------------------------------

func test_achievement_data_valid() -> void:
	var seen: Dictionary = {}
	ok(Content.achievements.size() >= 32, "at least 32 achievements")
	for a in Content.achievements:
		for k in ["id", "name", "desc", "glyph", "xp", "hidden", "cond", "reward"]:
			ok(a.has(k), "%s lacks %s" % [a.get("id", "?"), k])
		ok(not seen.has(a["id"]), "unique id %s" % a["id"])
		seen[a["id"]] = true
		eq(String(a["glyph"]).length(), 1, "single glyph %s" % a["id"])
		_check_cond(a["cond"], a["id"])
		if a["reward"] != "":
			var found: bool = false
			for c in Content.cosmetics:
				if c["id"] == a["reward"]:
					found = true
					eq(c["unlock"]["type"], "achievement", "reward cosmetic unlocks by achievement")
					eq(c["unlock"]["value"], a["id"], "reward cosmetic points back")
			ok(found, "reward %s exists" % a["reward"])
	for id in ["producer", "predator", "fortress", "swarm", "parasite", "symbiont", "scavenger", "ambusher", "extremophile", "boss_slayer", "boss_hunter", "dm_winner", "dm_underdog", "coop_victory", "daily_first"]:
		ok(seen.has(id), "required achievement %s" % id)


func _check_cond(c: Dictionary, id: String) -> void:
	match c["type"]:
		"run":
			var key: String = c["key"]
			ok(Profile.COUNTER_KEYS.has(key) or Profile.RUN_FIELDS.has(key) or Profile.DERIVED_RUN_KEYS.has(key), "%s run key %s" % [id, key])
			if c.has("mode"):
				ok(Profile.MODES.has(c["mode"]), "%s mode" % id)
			for k in c.get("max", {}).keys():
				ok(Profile.RUN_FIELDS.has(k) or Profile.COUNTER_KEYS.has(k), "%s max key %s" % [id, k])
		"lifetime":
			ok(Profile.COUNTER_KEYS.has(c["key"]) or Profile.LIFETIME_EXTRA.has(c["key"]), "%s lifetime key %s" % [id, c["key"]])
		"has_mutations":
			ok(c["all"].size() > 0)
			for m in c["all"]:
				ok(Content.mutations.has(m), "%s unknown mutation %s" % [id, m])
		"discover":
			ok(Profile.DISCOVERY_KINDS.has(c["kind"]), "%s kind" % id)
		"all":
			for s in c["conds"]:
				_check_cond(s, id)
		_:
			fail("%s unknown cond type %s" % [id, str(c["type"])])


func test_cosmetic_data_valid() -> void:
	var cats: Array = ["membrane", "palette", "glow", "particles", "profile", "victory", "report_theme", "title"]
	var per: Dictionary = {}
	var defaults: Dictionary = {}
	var ids: Dictionary = {}
	var ach_ids: Dictionary = {}
	for a in Content.achievements:
		ach_ids[a["id"]] = true
	var store_items: int = 0
	for c in Content.cosmetics:
		ok(not ids.has(c["id"]), "unique %s" % c["id"])
		ids[c["id"]] = true
		ok(cats.has(c["category"]), "category %s" % c["category"])
		per[c["category"]] = int(per.get(c["category"], 0)) + 1
		var u: Dictionary = c["unlock"]
		if u["type"] == "default":
			defaults[c["category"]] = int(defaults.get(c["category"], 0)) + 1
		elif u["type"] == "achievement":
			ok(ach_ids.has(u["value"]), "%s unknown achievement" % c["id"])
		elif u["type"] == "level":
			ok(int(u["value"]) >= 1)
		elif u["type"] == "store":
			store_items += 1
		else:
			fail("unknown unlock type")
		_check_params(c)
	for cat in cats:
		ok(int(per.get(cat, 0)) >= 4, "%s has >= 4 items" % cat)
		eq(int(defaults.get(cat, 0)), 1, "%s has one default" % cat)
	ok(store_items >= 1)


func _is_hex(s: Variant) -> bool:
	return s is String and s.length() == 7 and s.begins_with("#") and s.substr(1).is_valid_hex_number()


func _check_params(c: Dictionary) -> void:
	var p: Dictionary = c["params"]
	var id: String = c["id"]
	match c["category"]:
		"membrane":
			ok(["smooth", "ridged", "dotted", "double"].has(p["style"]), id)
			ok(p["thickness"] >= 0.8 and p["thickness"] <= 1.5, id)
			ok(p["opacity"] >= 0.6 and p["opacity"] <= 1.0, id)
		"palette":
			ok(p["hue_shift"] >= -0.5 and p["hue_shift"] <= 0.5, id)
			ok(p["saturation"] >= 0.6 and p["saturation"] <= 1.3, id)
			ok(_is_hex(p["accent"]), id)
		"glow":
			ok(_is_hex(p["color"]) and p["strength"] >= 0 and p["strength"] <= 1 and p["pulse"] >= 0 and p["pulse"] <= 2, id)
		"particles":
			ok(["dot", "ring", "spark", "spore"].has(p["shape"]) and _is_hex(p["color"]) and p["count"] >= 4 and p["count"] <= 16, id)
		"profile":
			ok(["ring", "hex", "helix", "petal"].has(p["frame"]) and _is_hex(p["color"]), id)
		"victory":
			ok(["burst", "spiral", "rain", "bloom"].has(p["effect"]) and _is_hex(p["color"]), id)
		"report_theme":
			for k in ["bg_top", "bg_bottom", "accent", "text"]:
				ok(_is_hex(p[k]), "%s %s" % [id, k])
		"title":
			ok(p["text"] is String and p["text"] != "", id)


# ---- profiles ----------------------------------------------------------------------------------

func test_payment_provider_disabled() -> void:
	var p: PaymentProvider = PaymentProvider.current()
	ok(not p.is_available())
	eq(p.list_products(), [])
	var r: Dictionary = p.purchase("pack_crystal")
	ok(not r["ok"])
	ok(String(r["error"]).begins_with("Purchases are disabled"))
	ok(not Profile.grant("membrane_crystal", "store"), "store grants refused")
	ok(not Profile.owns("membrane_crystal"))
	ok(Profile.equip("membrane_crystal") != "")


func test_profile_isolation_and_import() -> void:
	eq(Profile.create("Alice!"), "")
	ne(Profile.create("alice"), "", "duplicate rejected")
	ne(Profile.create("!!!"), "", "empty name rejected")
	var code: String = _code(["flagella"])
	eq(Profile.save_genome(code, "mine"), "")
	eq(Profile.genomes().size(), 1)
	eq(Profile.switch("alice"), "")
	eq(Profile.current, "alice")
	eq(Settings.value("active_profile"), "alice")
	eq(Profile.genomes().size(), 0, "genome absent in other profile")
	eq(Profile.save_genome(code, "imported"), "", "importable by code")
	eq(Profile.genomes().size(), 1)
	ok(Profile.list_profiles().has("default") and Profile.list_profiles().has("alice"))
	eq(Profile.switch("default"), "")
	eq(Profile.genomes().size(), 1)
	ne(Profile.delete_profile("default"), "", "active profile cannot be deleted")
	eq(Profile.delete_profile("alice"), "")
	ok(not Profile.list_profiles().has("alice"))
	ne(Profile.switch("alice"), "")
	ne(Profile.data["guest_id"], "", "guest id exists")
	ok(Profile.sanitize_name("A b_C-9!xxxxxxxxxxxxxxxxxxx").length() <= 16)


func test_profile_persists_across_reload() -> void:
	Profile.discover("species", "driftgrazer")
	Profile.add_xp(50)
	var gid: String = Profile.data["guest_id"]
	Profile.data = {}
	Profile.load("default")
	eq(Profile.data["guest_id"], gid)
	ok(Profile.discovered("species").has("driftgrazer"))
	near(Profile.data["xp"], 50.0)


func test_migration_v1_to_v2() -> void:
	var good: String = _code(["flagella"])
	Store.save_json("profiles/old/profile.json", {"xp": 40, "genomes": [good, "garbage", good.to_lower()]}, 1)
	Profile.load("old")
	eq(Profile.load_error, "")
	eq(Profile.data["genomes"].size(), 2, "strings upgraded, garbage dropped")
	ok(Profile.data["genomes"][0] is Dictionary)
	eq(Profile.data["genomes"][0]["code"], good)
	near(Profile.data["xp"], 40.0)
	Profile.save()
	var r: Dictionary = Store.load_json("profiles/old/profile.json", 2)
	ok(r["ok"], "saved back at v2 without needing migration")
	ok(r["data"]["genomes"][0] is Dictionary)


func test_newer_profile_version_not_clobbered() -> void:
	Store.save_json("profiles/future/profile.json", {"xp": 1}, 99)
	Profile.load("future")
	ne(Profile.load_error, "")
	Profile.add_xp(10)
	var r: Dictionary = Store.load_json("profiles/future/profile.json", 99)
	ok(r["ok"] and r["data"]["xp"] == 1, "future file untouched")


func test_xp_and_levels() -> void:
	near(Profile.xp_for_level(1), 120.0)
	near(Profile.xp_for_level(2), 150.0)
	eq(Profile.level(), 1)
	var r: Dictionary = Profile.add_xp(119.0)
	eq(r["levels"], [])
	r = Profile.add_xp(1.0)
	eq(r["levels"], [2])
	eq(Profile.level(), 2)
	r = Profile.add_xp(1000.0)
	ok(r["levels"].size() >= 2)
	ok(Profile.owns("palette_ember"), "level 2 cosmetic unlocked")
	ok(r["cosmetics"].size() > 0 or Profile.level() > 2)
	Profile.add_xp(-5.0)
	Profile.add_xp(NAN)
	eq(Profile.level(), Profile.level())


func test_cosmetics_equip() -> void:
	eq(Profile.equipped("glow"), "glow_soft", "default")
	ne(Profile.equip("glow_nova"), "", "not owned")
	ne(Profile.equip("nonexistent"), "")
	Profile.add_xp(100000.0)
	eq(Profile.equip("glow_nova"), "")
	eq(Profile.equipped("glow"), "glow_nova")
	eq(Profile.equip("glow_ember"), "")
	eq(Profile.equipped("glow"), "glow_ember", "one per category")
	eq(Profile.equipped_params("glow")["color"], "#ff7a3c")
	eq(Profile.equipped("title"), "title_microbe")
	eq(Profile.equipped_params("membrane")["style"], "smooth")


func test_record_run_grants() -> void:
	var res: Dictionary = Profile.record_run(_run({"mode": "solo", "outcome": "defeat", "max_stage": 3, "counters": {"eaten": 20, "kills": 9, "divisions": 3}}))
	ok(res["achievements"].has("first_steps"))
	ok(res["achievements"].has("first_meal"))
	ok(res["achievements"].has("stage3"))
	ok(res["achievements"].has("predator"))
	ok(res["best"])
	# xp: 100*0.2 + 9*6 + 1*5 + 2*20 = 119 plus achievement xp
	gt(res["xp"], 119.0)
	ok(res["discoveries"].has("mutation:flagella"))
	ok(res["discoveries"].has("species:driftgrazer"))
	ok(res["discoveries"].has("combo:Protocyta simplex"))
	ok(res["discoveries"].has("cell:core"))
	ok(res["discoveries"].has("biome:sunlit"))
	ok(Profile.has_achievement("predator"))
	ok(res["cosmetics"].has("particles_sparks"), "achievement reward granted")
	ok(Profile.owns("particles_sparks"))
	eq(Profile.achievement_progress("predator"), [8.0, 8.0])
	eq(Profile.data["history"].size(), 1)
	var res2: Dictionary = Profile.record_run(_run({"score": 400}))
	ok(not res2["best"])
	ok(not res2["achievements"].has("first_steps"), "not granted twice")
	eq(res2["discoveries"], [])
	eq(Profile.board("solo").size(), 2)
	eq(Profile.board("solo")[0]["score"], 500)
	near(Profile.lifetime("runs"), 2.0)
	near(Profile.lifetime("eaten"), 40.0)


func test_xp_formula_and_win() -> void:
	var res: Dictionary = Profile.record_run(_run({"mode": "deathmatch", "placement": 1, "participants": 6, "time_alive": 200.0, "mutations": ["flagella", "cilia"], "max_stage": 3, "counters": {"kills": 3}}))
	# 40 + 18 + 10 + 40 + 80 win bonus = 188 plus achievements
	var ach_xp: float = 0.0
	for id in res["achievements"]:
		ach_xp += float(Profile._ach_def(id)["xp"])
	near(res["xp"], 188.0 + ach_xp, 0.01)
	ok(res["achievements"].has("dm_winner"))
	ok(res["achievements"].has("dm_podium"))
	ok(res["achievements"].has("dm_underdog"), "max_cells 3 <= 4")


func test_underdog_and_bounds() -> void:
	var res: Dictionary = Profile.record_run(_run({"mode": "deathmatch", "placement": 1, "participants": 4, "max_cells": 9}))
	ok(res["achievements"].has("dm_winner"))
	ok(not res["achievements"].has("dm_underdog"))
	res = Profile.record_run(_run({"mode": "deathmatch", "placement": 1, "participants": 4, "max_cells": 4}))
	ok(res["achievements"].has("dm_underdog"))


func test_sandbox_grants_nothing() -> void:
	var before: Dictionary = Profile.data.duplicate(true)
	var res: Dictionary = Profile.record_run(_run({"mode": "sandbox", "max_stage": 4, "counters": {"kills": 99}}))
	eq(res["xp"], 0.0)
	eq(res["achievements"], [])
	eq(res["discoveries"], [])
	eq(Profile.data["stats"], before["stats"])
	eq(Profile.data["xp"], before["xp"])
	eq(Profile.data["history"].size(), 0)


func test_has_mutations_and_all_cond() -> void:
	var res: Dictionary = Profile.record_run(_run({"mutations": ["photosynthesis"], "counters": {"energy_made": 250}}))
	ok(res["achievements"].has("producer"))
	var res2: Dictionary = Profile.record_run(_run({"mutations": ["camouflage"], "counters": {"ambushes": 2}}))
	ok(not res2["achievements"].has("ambusher"))
	eq(Profile.achievement_progress("ambusher")[1], 2.0)
	var res3: Dictionary = Profile.record_run(_run({"mutations": ["camouflage"], "counters": {"ambushes": 5}}))
	ok(res3["achievements"].has("ambusher"))


func test_leaderboard_validation_and_order() -> void:
	eq(Profile.submit_score("solo", 100, "a"), 1)
	eq(Profile.submit_score("solo", 300, "b"), 1)
	eq(Profile.submit_score("solo", 200, "c"), 2)
	eq(Profile.submit_score("solo", 200, "d"), 3, "ties rank after earlier entries")
	eq(Profile.submit_score("solo", -1, ""), -1)
	eq(Profile.submit_score("solo", 10_000_001, ""), -1)
	eq(Profile.submit_score("solo", INF, ""), -1)
	eq(Profile.submit_score("solo", NAN, ""), -1)
	eq(Profile.submit_score("", 5, ""), -1)
	eq(Profile.submit_score("k".repeat(41), 5, ""), -1)
	eq(Profile.submit_score("solo", "9", ""), -1)
	var b: Array = Profile.board("solo")
	eq(b.size(), 4)
	for i in range(1, b.size()):
		ok(b[i - 1]["score"] >= b[i]["score"])
	for i in 30:
		Profile.submit_score("deathmatch", 1000 + i, "")
	eq(Profile.board("deathmatch").size(), 20)
	eq(Profile.submit_score("deathmatch", 1, ""), -1, "too low for a full board")
	eq(Profile.board("deathmatch")[0]["score"], 1029)
	ok(Profile.board("deathmatch")[0].has("name") and Profile.board("deathmatch")[0].has("date") and Profile.board("deathmatch")[0].has("detail"))
	ok(not Profile.board("deathmatch")[0].has("guest_id"))


func test_daily_determinism() -> void:
	var a: Dictionary = Daily.for_date("2026-03-04")
	var b: Dictionary = Daily.for_date("2026-03-04")
	eq(a, b)
	eq(a["seed"], b["seed"])
	for k in ["id", "date", "seed", "name", "desc", "difficulty", "start_biome", "start_mutations", "time_limit"]:
		ok(a.has(k), k)
	var seeds: Dictionary = {}
	var names: Dictionary = {}
	for d in 30:
		var date: String = "2026-04-%02d" % (d + 1)
		seeds[Daily.for_date(date)["seed"]] = true
		names[Daily.for_date(date)["name"]] = true
	eq(seeds.size(), 30, "different dates differ")
	ok(names.size() >= 3, "templates vary")
	eq(Daily.fnv32("2026-03-04"), Daily.fnv32("2026-03-04"))
	eq(Daily.today().length(), 10)
	eq(Daily.score({"score": 99_999_999}), 10_000_000)
	eq(Daily.score({"score": -5}), 0)
	eq(Daily.score({"score": 1234}), 1234)


func test_daily_history() -> void:
	Profile.record_run(_run({"mode": "daily", "date": "2026-02-01", "score": 700}))
	Profile.record_run(_run({"mode": "daily", "date": "2026-02-01", "score": 900}))
	Profile.record_run(_run({"mode": "daily", "date": "2026-02-02", "score": 100}))
	eq(Profile.challenge_best("2026-02-01"), 900)
	eq(Profile.challenge_best("2026-01-01"), 0)
	var h: Array = Profile.challenge_history()
	eq(h.size(), 2)
	eq(h[0]["date"], "2026-02-02")
	eq(h[1]["runs"], 2)
	eq(Profile.board("daily:2026-02-01").size(), 2)
	ok(Profile.has_achievement("daily_first"))


func test_genome_library() -> void:
	ne(Profile.save_genome("garbage", "x"), "")
	ne(Profile.save_genome("OG1-AAAAA-AAAAA", "x"), "")
	ne(Profile.save_genome("", "x"), "")
	var code: String = _code(["flagella"])
	eq(Profile.save_genome(code, "Nice\u0001 one"), "")
	ne(Profile.save_genome(code, "again"), "", "dedupe")
	var g: Dictionary = Profile.genomes()[0]
	eq(g["label"], "Nice one")
	for k in ["code", "label", "species", "cells", "mutations", "saved_at"]:
		ok(g.has(k), k)
	eq(g["cells"], 2)
	eq(g["mutations"], 1)
	ok(Profile.has_achievement("genome_collector"))
	for i in 70:
		Profile.save_genome(_code([], i), "g%d" % i)
	eq(Profile.genomes().size(), 60, "capped")
	Profile.delete_genome(0)
	eq(Profile.genomes().size(), 59)
	Profile.delete_genome(999)
	eq(Profile.genomes().size(), 59)


func test_discoveries() -> void:
	ok(Profile.discover("boss", "devourer"))
	ok(not Profile.discover("boss", "devourer"))
	ok(not Profile.discover("bogus", "x"))
	eq(Profile.discovery_count("boss"), 1)
	eq(Profile.discovery_count("virus"), 0)


func test_history_cap_and_replays() -> void:
	for i in 55:
		Profile.record_run(_run({"score": i}))
	eq(Profile.data["history"].size(), 50)
	for i in 22:
		Store.write_bytes("replays/r%d.bin" % i, PackedByteArray([i]))
		Profile.add_replay({"file": "replays/r%d.bin" % i, "mode": "solo", "score": i})
	eq(Profile.replays().size(), 20)
	ok(not Store.exists("replays/r0.bin"), "oldest file deleted")
	ok(not Store.exists("replays/r1.bin"))
	ok(Store.exists("replays/r2.bin"))
	eq(Profile.replays()[0]["file"], "replays/r21.bin", "newest first")
	Profile.remove_replay("replays/r21.bin")
	ok(not Store.exists("replays/r21.bin"))
	eq(Profile.replays().size(), 19)


func test_save_slots() -> void:
	Store.save_json(Profile.saves_dir() + "/slot1.json", {"summary": {"stage": 3, "species": "X"}, "world": {}}, 1)
	Store.save_json(Profile.saves_dir() + "/slot2.json", {"world": {}}, 1)
	var slots: Array = Profile.save_slots()
	eq(slots.size(), 2)
	eq(slots[0]["file"], "slot1.json")
	eq(slots[0]["summary"]["stage"], 3)
	eq(slots[1]["summary"], {})
