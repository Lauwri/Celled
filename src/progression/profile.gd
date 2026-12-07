class_name Profile
extends RefCounted
## Local player profiles: XP, achievements, discoveries, genome library, cosmetics, leaderboards, history.
## Stored at profiles/<name>/profile.json (via Store). All mutating functions save.

const VERSION: int = 2
const MAX_LEVEL: int = 100
const HISTORY_CAP: int = 50
const GENOME_CAP: int = 60
const REPLAY_CAP: int = 20
const BOARD_CAP: int = 20
const MAX_SCORE: int = 10_000_000
const MODES: Array = ["solo", "coop", "deathmatch", "daily", "sandbox"]
const OUTCOMES: Array = ["victory", "defeat", "time", "quit"]
const DISCOVERY_KINDS: Array = ["species", "boss", "mutation", "cell", "combo", "biome", "virus"]
const GRANT_SOURCES: Array = ["default", "level", "achievement", "store", "code"]
const COUNTER_KEYS: Array = [
	"eaten", "eaten_plant", "eaten_meat", "eaten_debris", "eaten_gene", "kills", "rival_kills", "boss_kills",
	"giant_kills", "dmg_dealt", "dmg_taken", "cells_destroyed", "cells_lost", "divisions", "mutations",
	"viral_mutations", "infections", "infections_resisted", "recoveries", "offspring", "bonds", "ally_healed",
	"ally_time", "symbiosis_time", "given", "drained", "latches", "parasitized", "ambushes", "shed",
	"abilities_used", "energy_made", "healed", "starve_time", "anoxia_time", "heat_time", "toxin_time",
]
## Extra lifetime stats beyond the summed counters.
const LIFETIME_EXTRA: Array = ["runs", "wins", "play_time", "xp_total", "daily_runs", "genomes_saved", "best_stage", "best_cells"]
## Run-condition keys that are derived rather than read directly.
const DERIVED_RUN_KEYS: Array = ["mutation_count", "cell_type_count", "biomes_count", "win", "top3", "victory"]
const RUN_FIELDS: Array = ["score", "time_alive", "max_cells", "max_stage", "placement", "participants"]

static var data: Dictionary = {}
static var current: String = ""
## Non-empty when the profile file could not be loaded (e.g. newer version); saving is then disabled.
static var load_error: String = ""


# ---- names & files ------------------------------------------------------------------------

static func sanitize_name(name: String) -> String:
	var out: String = ""
	for ch in name.to_lower():
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") or ch == "_" or ch == "-":
			out += ch
	return out.substr(0, 16)


static func _path(name: String) -> String:
	return "profiles/%s/profile.json" % name


static func _blank() -> Dictionary:
	return {
		"guest_id": Crypto.new().generate_random_bytes(16).hex_encode(),
		"created": int(Time.get_unix_time_from_system()),
		"xp": 0.0, "stats": {}, "best": {}, "genomes": [], "discoveries": {}, "achievements": {},
		"progress": {}, "entitlements": [], "equipped": {}, "history": [], "boards": {},
		"challenges": {}, "replays": [],
	}


static func _normalize(d: Dictionary) -> Dictionary:
	var out: Dictionary = _blank()
	for k in out.keys():
		if d.has(k) and typeof(d[k]) == typeof(out[k]):
			out[k] = d[k]
		elif d.has(k) and out[k] is float and (d[k] is int):
			out[k] = float(d[k])
	if str(out["guest_id"]).length() < 8:
		out["guest_id"] = Crypto.new().generate_random_bytes(16).hex_encode()
	return out


## v1 stored `genomes` as an array of code strings; v2 stores dictionaries with metadata.
static func _migrate(d: Dictionary, from_version: int) -> Dictionary:
	var out: Dictionary = d.duplicate(true)
	if from_version < 2:
		var upgraded: Array = []
		for g in out.get("genomes", []):
			if g is String:
				var entry: Dictionary = _genome_entry(g, "Imported")
				if not entry.is_empty():
					upgraded.append(entry)
			elif g is Dictionary:
				upgraded.append(g)
		out["genomes"] = upgraded
	return out


static func _genome_entry(code: String, label: String) -> Dictionary:
	var r: Dictionary = Genome.decode(code)
	if not r["ok"]:
		return {}
	var g: Genome = r["genome"]
	return {
		"code": g.encode(), "label": Settings._strip(label, 24), "species": g.species_name(),
		"cells": g.cells.size(), "mutations": g.mutations.size(), "saved_at": int(Time.get_unix_time_from_system()),
	}


static func load(name: String = "") -> void:
	Content.ensure()
	var n: String = sanitize_name(name if name != "" else str(Settings.value("active_profile")))
	if n == "":
		n = "default"
	current = n
	load_error = ""
	var r: Dictionary = Store.load_json(_path(n), VERSION, _migrate)
	if r["ok"]:
		data = _normalize(r["data"])
	elif r["error"] == "not found":
		data = _blank()
		unlock_check()
		save()
	else:
		data = _blank()
		load_error = str(r["error"])


static func save() -> void:
	if current == "" or load_error != "":
		return
	Store.save_json(_path(current), data, VERSION)


static func list_profiles() -> Array:
	var out: Array = []
	for d in Store.list_dirs("profiles"):
		if Store.exists(_path(d)):
			out.append(d)
	return out


static func create(name: String) -> String:
	var n: String = sanitize_name(name)
	if n == "":
		return "Invalid profile name"
	if Store.exists(_path(n)):
		return "Profile already exists"
	var keep_data: Dictionary = data
	var keep_cur: String = current
	var keep_err: String = load_error
	current = n
	load_error = ""
	data = _blank()
	unlock_check()
	save()
	data = keep_data
	current = keep_cur
	load_error = keep_err
	return ""


static func delete_profile(name: String) -> String:
	var n: String = sanitize_name(name)
	if n == "" or not Store.exists(_path(n)):
		return "No such profile"
	if n == current:
		return "Cannot delete the active profile"
	Store.delete_dir("profiles/%s" % n)
	return ""


static func switch(name: String) -> String:
	var n: String = sanitize_name(name)
	if n == "" or not Store.exists(_path(n)):
		return "No such profile"
	save()
	Profile.load(n)
	Settings.set_value("active_profile", n)
	return ""


static func public_name() -> String:
	return str(Settings.value("player_name"))


# ---- XP & levels --------------------------------------------------------------------------

## XP needed to advance from `level` to `level + 1`.
static func xp_for_level(level: int) -> float:
	var cfg: Dictionary = Content.balance.get("xp", {})
	return float(cfg.get("level_base", 120.0)) * pow(float(cfg.get("level_growth", 1.25)), maxi(level - 1, 0))


static func level() -> int:
	var rem: float = float(data.get("xp", 0.0))
	var lvl: int = 1
	while lvl < MAX_LEVEL and rem >= xp_for_level(lvl):
		rem -= xp_for_level(lvl)
		lvl += 1
	return lvl


## XP progress inside the current level as [current, needed].
static func level_progress() -> Array:
	var rem: float = float(data.get("xp", 0.0))
	var lvl: int = 1
	while lvl < MAX_LEVEL and rem >= xp_for_level(lvl):
		rem -= xp_for_level(lvl)
		lvl += 1
	return [rem, xp_for_level(lvl)]


static func _add_xp_raw(amount: float) -> void:
	if not is_finite(amount) or amount <= 0.0:
		return
	amount = minf(amount, 1_000_000.0)
	data["xp"] = float(data.get("xp", 0.0)) + amount
	_stat_add("xp_total", amount)


static func add_xp(amount: float) -> Dictionary:
	var before: int = level()
	_add_xp_raw(amount)
	var levels: Array = range(before + 1, level() + 1)
	var cos: Array = unlock_check()
	save()
	return {"levels": levels, "cosmetics": cos}


# ---- stats ----------------------------------------------------------------------------------

static func _stats() -> Dictionary:
	return data["stats"]


static func _stat_add(key: String, amount: float) -> void:
	_stats()[key] = float(_stats().get(key, 0)) + amount


static func _stat_max(key: String, v: float) -> void:
	_stats()[key] = maxf(float(_stats().get(key, 0)), v)


static func lifetime(key: String) -> float:
	return float(_stats().get(key, 0))


# ---- runs -------------------------------------------------------------------------------------

static func _num(v: Variant, lo: float, hi: float) -> float:
	if not (v is float or v is int) or not is_finite(float(v)):
		return lo
	return clampf(float(v), lo, hi)


static func _clean_run(run: Dictionary) -> Dictionary:
	var r: Dictionary = {}
	r["mode"] = str(run.get("mode", "solo"))
	r["outcome"] = str(run.get("outcome", "defeat"))
	if not OUTCOMES.has(r["outcome"]):
		r["outcome"] = "defeat"
	r["placement"] = int(_num(run.get("placement", 0), 0, 1000))
	r["participants"] = int(_num(run.get("participants", 1), 0, 1000))
	r["score"] = int(_num(run.get("score", 0), 0, MAX_SCORE))
	r["time_alive"] = _num(run.get("time_alive", 0.0), 0.0, 86400.0)
	r["max_cells"] = int(_num(run.get("max_cells", 1), 0, 1000))
	r["max_stage"] = int(_num(run.get("max_stage", 1), 1, 4))
	var counters: Dictionary = {}
	var rc: Variant = run.get("counters", {})
	if rc is Dictionary:
		for k in COUNTER_KEYS:
			counters[k] = _num(rc.get(k, 0), 0.0, 1.0e9)
	else:
		for k in COUNTER_KEYS:
			counters[k] = 0.0
	r["counters"] = counters
	for k in ["mutations", "cell_types", "biomes", "discovered"]:
		var arr: Array = []
		var src: Variant = run.get(k, [])
		if src is Array:
			for e in src:
				if e is String and e.length() > 0 and e.length() <= 64 and not arr.has(e):
					arr.append(e)
		r[k] = arr
	r["species"] = Settings._strip(str(run.get("species", "")), 64)
	r["genome"] = str(run.get("genome", "")).substr(0, 700)
	r["difficulty"] = str(run.get("difficulty", "normal"))
	r["permadeath"] = bool(run.get("permadeath", false))
	var date: String = str(run.get("date", ""))
	r["date"] = date if Daily.valid_date(date) else Daily.today()
	r["daily_id"] = str(run.get("daily_id", "")).substr(0, 40)
	var won: bool = false
	if r["mode"] == "deathmatch":
		won = r["placement"] == 1 and r["participants"] >= 2
	elif r["mode"] == "coop":
		won = r["outcome"] == "victory"
	r["win"] = won
	return r


## Value of a run condition key: run field, derived value or counter.
static func _run_value(run: Dictionary, key: String) -> float:
	if run.is_empty():
		return 0.0
	match key:
		"mutation_count":
			return float(run["mutations"].size())
		"cell_type_count":
			return float(run["cell_types"].size())
		"biomes_count":
			return float(run["biomes"].size())
		"win":
			return 1.0 if run["win"] else 0.0
		"victory":
			return 1.0 if run["outcome"] == "victory" else 0.0
		"top3":
			return 1.0 if (run["mode"] == "deathmatch" and run["placement"] >= 1 and run["placement"] <= 3 and run["participants"] >= 4) else 0.0
	if RUN_FIELDS.has(key):
		return float(run[key])
	return float(run["counters"].get(key, 0.0))


static func record_run(run: Dictionary) -> Dictionary:
	var res: Dictionary = {"xp": 0.0, "levels": [], "achievements": [], "cosmetics": [], "discoveries": [], "best": false}
	if str(run.get("mode", "solo")) == "sandbox" or not MODES.has(str(run.get("mode", "solo"))):
		return res
	var r: Dictionary = _clean_run(run)
	var mode: String = r["mode"]
	var c: Dictionary = r["counters"]
	var lvl_before: int = level()

	# lifetime statistics
	_stat_add("runs", 1)
	_stat_add("runs_" + mode, 1)
	if r["win"]:
		_stat_add("wins", 1)
		_stat_add("wins_" + mode, 1)
	if mode == "daily":
		_stat_add("daily_runs", 1)
	_stat_add("play_time", r["time_alive"])
	for k in COUNTER_KEYS:
		_stat_add(k, c[k])
	_stat_max("best_stage", r["max_stage"])
	_stat_max("best_cells", r["max_cells"])
	var prev_best: int = int(data["best"].get(mode, 0))
	if r["score"] > prev_best:
		data["best"][mode] = r["score"]
		res["best"] = true

	# discoveries
	var found: Array = []
	for m in r["mutations"]:
		if Content.mutations.has(m) and _discover_raw("mutation", m):
			found.append("mutation:" + m)
	for ct in r["cell_types"]:
		if Content.cells.has(ct) and _discover_raw("cell", ct):
			found.append("cell:" + ct)
	for b in r["biomes"]:
		if Content.biomes.has(b) and _discover_raw("biome", b):
			found.append("biome:" + b)
	for d in r["discovered"]:
		var kind: String = ""
		if Content.species.has(d):
			kind = "species"
		elif Content.bosses.has(d):
			kind = "boss"
		elif Content.viruses.has(d):
			kind = "virus"
		if kind != "" and _discover_raw(kind, d):
			found.append("%s:%s" % [kind, d])
	if r["species"] != "" and _discover_raw("combo", r["species"]):
		found.append("combo:" + r["species"])
	res["discoveries"] = found

	# experience
	var xp_cfg: Dictionary = Content.balance.get("xp", {})
	var xp: float = r["time_alive"] * float(xp_cfg.get("per_second", 0.2))
	xp += c["kills"] * float(xp_cfg.get("per_kill", 6.0))
	xp += r["mutations"].size() * float(xp_cfg.get("per_mutation", 5.0))
	xp += (r["max_stage"] - 1) * float(xp_cfg.get("per_stage", 20.0))
	if r["win"]:
		xp += float(xp_cfg.get("win", 80.0))
	_add_xp_raw(xp)

	# history, leaderboards, daily history
	var hist: Array = data["history"]
	hist.append({
		"date": r["date"], "mode": mode, "outcome": r["outcome"], "score": r["score"], "placement": r["placement"],
		"participants": r["participants"], "time_alive": r["time_alive"], "species": r["species"],
		"max_stage": r["max_stage"], "xp": xp, "difficulty": r["difficulty"],
	})
	while hist.size() > HISTORY_CAP:
		hist.remove_at(0)
	if r["score"] > 0:
		submit_score("daily:" + r["date"] if mode == "daily" else mode, r["score"], r["species"], true)
	if mode == "daily":
		var ch: Dictionary = data["challenges"]
		var entry: Dictionary = ch.get(r["date"], {"id": "daily-" + r["date"], "best": 0, "runs": 0})
		entry["best"] = maxi(int(entry["best"]), Daily.score(r))
		entry["runs"] = int(entry["runs"]) + 1
		ch[r["date"]] = entry
		_prune_dated(ch, 60)

	# achievements and rewards
	var cosmetics: Array = []
	var ach_xp: float = 0.0
	for id in _check_achievements(r, cosmetics):
		res["achievements"].append(id)
		ach_xp += float(_ach_def(id).get("xp", 0))
	_add_xp_raw(ach_xp)
	for cid in unlock_check():
		cosmetics.append(cid)
	res["cosmetics"] = cosmetics
	res["xp"] = xp + ach_xp
	res["levels"] = range(lvl_before + 1, level() + 1)
	save()
	return res


static func _prune_dated(d: Dictionary, keep: int) -> void:
	var keys: Array = d.keys()
	keys.sort()
	while keys.size() > keep:
		d.erase(keys.pop_front())


# ---- achievements -----------------------------------------------------------------------------

static func _ach_def(id: String) -> Dictionary:
	Content.ensure()
	for a in Content.achievements:
		if a["id"] == id:
			return a
	return {}


static func has_achievement(id: String) -> bool:
	return data["achievements"].has(id)


static func unlocked_achievements() -> Array:
	var ids: Array = data["achievements"].keys()
	ids.sort()
	return ids


## Returns [current, target] for a condition against the run (empty run = lifetime state only).
static func _eval(cond: Dictionary, run: Dictionary) -> Array:
	var t: String = str(cond.get("type", ""))
	match t:
		"run":
			var tgt: float = float(cond.get("value", 1))
			if run.is_empty():
				return [0.0, tgt]
			if cond.has("mode") and cond["mode"] != run["mode"]:
				return [0.0, tgt]
			var mx: Dictionary = cond.get("max", {})
			for k in mx.keys():
				if _run_value(run, str(k)) > float(mx[k]):
					return [0.0, tgt]
			return [_run_value(run, str(cond.get("key", ""))), tgt]
		"lifetime":
			return [lifetime(str(cond.get("key", ""))), float(cond.get("value", 1))]
		"has_mutations":
			var need: Array = cond.get("all", [])
			var have: int = 0
			if not run.is_empty():
				for m in need:
					if run["mutations"].has(m):
						have += 1
			return [float(have), float(need.size())]
		"discover":
			return [float(discovery_count(str(cond.get("kind", "")))), float(cond.get("value", 1))]
		"all":
			var subs: Array = cond.get("conds", [])
			var met: int = 0
			for s in subs:
				var p: Array = _eval(s, run)
				if p[0] >= p[1]:
					met += 1
			return [float(met), float(subs.size())]
	return [0.0, 1.0]


static func _check_achievements(run: Dictionary, reward_out: Array) -> Array:
	var newly: Array = []
	for a in Content.achievements:
		var id: String = a["id"]
		if has_achievement(id):
			continue
		var p: Array = _eval(a["cond"], run)
		var ctype: String = str(a["cond"].get("type", ""))
		if ctype != "lifetime" and ctype != "discover" and p[0] > float(data["progress"].get(id, 0.0)):
			data["progress"][id] = minf(p[0], p[1])
		if p[0] >= p[1]:
			data["achievements"][id] = int(Time.get_unix_time_from_system())
			newly.append(id)
			var reward: String = str(a.get("reward", ""))
			if reward != "" and grant(reward, "achievement", false):
				reward_out.append(reward)
	return newly


static func achievement_progress(id: String) -> Array:
	var a: Dictionary = _ach_def(id)
	if a.is_empty():
		return [0, 1]
	var p: Array = _eval(a["cond"], {})
	var tgt: float = p[1]
	if has_achievement(id):
		return [tgt, tgt]
	var ctype: String = str(a["cond"].get("type", ""))
	if ctype == "lifetime" or ctype == "discover":
		return [minf(p[0], tgt), tgt]
	return [minf(float(data["progress"].get(id, 0.0)), tgt), tgt]


# ---- genome library ---------------------------------------------------------------------------

static func genomes() -> Array:
	return data["genomes"].duplicate(true)


static func save_genome(code: String, label: String) -> String:
	var entry: Dictionary = _genome_entry(code, label)
	if entry.is_empty():
		return str(Genome.decode(code).get("error", "Invalid genome code"))
	for g in data["genomes"]:
		if g["code"] == entry["code"]:
			return "Genome already in library"
	if data["genomes"].size() >= GENOME_CAP:
		return "Genome library is full"
	if entry["label"] == "":
		entry["label"] = entry["species"]
	data["genomes"].append(entry)
	_stat_add("genomes_saved", 1)
	var rewards: Array = []
	for id in _check_achievements({}, rewards):
		_add_xp_raw(float(_ach_def(id).get("xp", 0)))
	unlock_check()
	save()
	return ""


static func delete_genome(index: int) -> void:
	if index >= 0 and index < data["genomes"].size():
		data["genomes"].remove_at(index)
		save()


# ---- discoveries ------------------------------------------------------------------------------

static func _discover_raw(kind: String, id: String) -> bool:
	if not DISCOVERY_KINDS.has(kind) or id == "" or id.length() > 64:
		return false
	var d: Dictionary = data["discoveries"]
	if not d.has(kind):
		d[kind] = {}
	if d[kind].has(id):
		return false
	d[kind][id] = int(Time.get_unix_time_from_system())
	return true


static func discover(kind: String, id: String) -> bool:
	var added: bool = _discover_raw(kind, id)
	if added:
		save()
	return added


static func discovered(kind: String) -> Dictionary:
	return data["discoveries"].get(kind, {}).duplicate()


static func discovery_count(kind: String) -> int:
	return data["discoveries"].get(kind, {}).size()


# ---- cosmetics & entitlements -----------------------------------------------------------------

static func _cosmetic(id: String) -> Dictionary:
	Content.ensure()
	for c in Content.cosmetics:
		if c["id"] == id:
			return c
	return {}


static func owns(id: String) -> bool:
	var c: Dictionary = _cosmetic(id)
	if c.is_empty():
		return false
	if c["unlock"]["type"] == "default":
		return true
	for e in data["entitlements"]:
		if e["id"] == id:
			return true
	return false


static func entitlements() -> Array:
	return data["entitlements"].duplicate(true)


## Records an entitlement. Store grants are refused while no payment provider is available.
static func grant(id: String, source: String, do_save: bool = true) -> bool:
	if _cosmetic(id).is_empty() or not GRANT_SOURCES.has(source):
		return false
	if source == "store" and not PaymentProvider.current().is_available():
		return false
	for e in data["entitlements"]:
		if e["id"] == id:
			return false
	data["entitlements"].append({"id": id, "source": source, "at": int(Time.get_unix_time_from_system())})
	if do_save:
		save()
	return true


## Grants every cosmetic whose (non-store) unlock rule is satisfied. Returns newly granted non-default ids.
static func unlock_check() -> Array:
	var out: Array = []
	var lvl: int = level()
	for c in Content.cosmetics:
		var u: Dictionary = c["unlock"]
		var t: String = str(u.get("type", ""))
		var id: String = c["id"]
		var already: bool = false
		for e in data["entitlements"]:
			if e["id"] == id:
				already = true
				break
		if already:
			continue
		if t == "default":
			grant(id, "default", false)
		elif t == "level" and lvl >= int(u.get("value", 9999)):
			if grant(id, "level", false):
				out.append(id)
		elif t == "achievement" and has_achievement(str(u.get("value", ""))):
			if grant(id, "achievement", false):
				out.append(id)
	return out


static func equip(id: String) -> String:
	var c: Dictionary = _cosmetic(id)
	if c.is_empty():
		return "Unknown cosmetic"
	if not owns(id):
		return "You do not own this cosmetic"
	data["equipped"][c["category"]] = id
	save()
	return ""


static func _category_default(category: String) -> String:
	for c in Content.cosmetics:
		if c["category"] == category and c["unlock"]["type"] == "default":
			return c["id"]
	return ""


static func equipped(category: String) -> String:
	var id: String = str(data["equipped"].get(category, ""))
	if id != "" and owns(id):
		return id
	return _category_default(category)


static func equipped_params(category: String) -> Dictionary:
	var c: Dictionary = _cosmetic(equipped(category))
	return c.get("params", {}).duplicate(true)


# ---- leaderboards -----------------------------------------------------------------------------

static func board(key: String) -> Array:
	return data["boards"].get(key, []).duplicate(true)


static func submit_score(key: String, score: Variant, detail: String = "", do_save: bool = true) -> int:
	if key.length() < 1 or key.length() > 40:
		return -1
	if not (score is int or score is float) or not is_finite(float(score)):
		return -1
	var s: float = float(score)
	if s < 0.0 or s > MAX_SCORE:
		return -1
	var boards: Dictionary = data["boards"]
	if not boards.has(key):
		boards[key] = []
	var list: Array = boards[key]
	var rank: int = 1
	for e in list:
		if float(e["score"]) >= s:
			rank += 1
	if rank > BOARD_CAP:
		return -1
	list.insert(rank - 1, {"name": public_name(), "score": int(s), "date": Daily.today(), "detail": Settings._strip(detail, 40)})
	while list.size() > BOARD_CAP:
		list.pop_back()
	var daily_keys: Array = []
	for k in boards.keys():
		if str(k).begins_with("daily:"):
			daily_keys.append(k)
	daily_keys.sort()
	while daily_keys.size() > 30:
		boards.erase(daily_keys.pop_front())
	if do_save:
		save()
	return rank


# ---- daily challenge history ------------------------------------------------------------------

static func challenge_best(date: String) -> int:
	return int(data["challenges"].get(date, {}).get("best", 0))


static func challenge_history() -> Array:
	var keys: Array = data["challenges"].keys()
	keys.sort()
	keys.reverse()
	var out: Array = []
	for k in keys:
		var e: Dictionary = data["challenges"][k].duplicate()
		e["date"] = k
		out.append(e)
	return out


static func match_history() -> Array:
	var h: Array = data["history"].duplicate(true)
	h.reverse()
	return h


# ---- replays & saves --------------------------------------------------------------------------

## meta must contain `file`: the Store-relative path of the replay file.
static func add_replay(meta: Dictionary) -> void:
	if not (meta.get("file") is String) or str(meta["file"]) == "":
		return
	var entry: Dictionary = {}
	for k in meta.keys():
		var v: Variant = meta[k]
		if v is String or v is int or v is float or v is bool:
			entry[str(k)] = v
	entry["saved_at"] = int(Time.get_unix_time_from_system())
	var list: Array = data["replays"]
	for i in range(list.size() - 1, -1, -1):
		if list[i]["file"] == entry["file"]:
			list.remove_at(i)
	list.append(entry)
	while list.size() > REPLAY_CAP:
		var old: Dictionary = list.pop_front()
		Store.delete(str(old["file"]))
	save()


static func replays() -> Array:
	var out: Array = data["replays"].duplicate(true)
	out.reverse()
	return out


static func remove_replay(file: String) -> void:
	var list: Array = data["replays"]
	for i in range(list.size() - 1, -1, -1):
		if list[i]["file"] == file:
			list.remove_at(i)
	Store.delete(file)
	save()


static func _identity(d: Dictionary, _from: int) -> Dictionary:
	return d


static func saves_dir() -> String:
	return "profiles/%s/saves" % current


static func save_slots() -> Array:
	var out: Array = []
	for f in Store.list(saves_dir()):
		if not f.ends_with(".json"):
			continue
		var r: Dictionary = Store.load_json(saves_dir() + "/" + f, 1_000_000, _identity)
		var summary: Dictionary = {}
		if r["ok"] and r["data"].get("summary") is Dictionary:
			summary = r["data"]["summary"]
		out.append({"file": f, "path": saves_dir() + "/" + f, "ok": r["ok"], "summary": summary, "saved_at": r.get("saved_at", 0)})
	return out
