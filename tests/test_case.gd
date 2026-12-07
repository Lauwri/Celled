class_name TestCase
extends RefCounted
## Minimal test base. Subclasses define methods named `test_*`; the runner calls each on a fresh instance.
## Async tests may `await tree.process_frame` (the runner awaits every test).

var tree: SceneTree
var failures: Array = []
var checks: int = 0


func before_each() -> void:
	pass


func after_each() -> void:
	pass


func ok(cond: bool, msg: String = "") -> bool:
	checks += 1
	if not cond:
		failures.append("expected true: %s" % msg)
	return cond


func eq(a: Variant, b: Variant, msg: String = "") -> bool:
	checks += 1
	if a != b:
		failures.append("expected %s == %s: %s" % [str(a), str(b), msg])
		return false
	return true


func ne(a: Variant, b: Variant, msg: String = "") -> bool:
	checks += 1
	if a == b:
		failures.append("expected %s != %s: %s" % [str(a), str(b), msg])
		return false
	return true


func near(a: float, b: float, eps: float = 0.001, msg: String = "") -> bool:
	checks += 1
	if absf(a - b) > eps:
		failures.append("expected %f ~= %f (eps %f): %s" % [a, b, eps, msg])
		return false
	return true


func gt(a: float, b: float, msg: String = "") -> bool:
	checks += 1
	if not a > b:
		failures.append("expected %f > %f: %s" % [a, b, msg])
		return false
	return true


func lt(a: float, b: float, msg: String = "") -> bool:
	checks += 1
	if not a < b:
		failures.append("expected %f < %f: %s" % [a, b, msg])
		return false
	return true


func fail(msg: String) -> void:
	checks += 1
	failures.append(msg)


# ---- helpers shared by many tests -------------------------------------------------------

## An empty world (no wild organisms, no random events) for deterministic unit tests.
static func empty_sim(seed_v: int = 1, mode: String = "sandbox") -> Sim:
	var s := Sim.new()
	s.setup(mode, seed_v, {"populate": false, "events": false, "size": 2400})
	# nothing wild may appear on its own: no breeding targets, no ambient virus particles
	for k in s.eco.targets.keys():
		s.eco.targets[k] = 0
	s.eco.ramp_full.clear()
	s.eco.virus_timer = 1.0e9
	return s


## Spawns a player-owned organism from a list of [q, r, type] cells and mutation ids.
static func make_org(sim: Sim, cells: Array, mutations: Array = [], at: Vector2 = Vector2(1200, 300), slot: int = 0) -> Organism:
	var g := Genome.new()
	g.cells = cells.duplicate(true)
	g.mutations = mutations.duplicate()
	g.hue = 0.5
	var o: Organism = sim.spawn_player(slot, g, at)
	o.rot = 0.0
	o.update_world()
	return o


static func run(sim: Sim, seconds: float) -> void:
	for _i in int(seconds / sim.dt):
		sim.step()


## Stops ambient food from spawning (the world stays exactly as the test builds it).
static func no_food(sim: Sim) -> void:
	sim.food.cap = 0


## A point inside the requested biome of the 2400-unit sandbox world.
static func biome_pos(sim: Sim, biome: String) -> Vector2:
	match biome:
		"sunlit":
			return Vector2(1200, 300)
		"depths":
			return Vector2(400, 2300)
		"sediment":
			return Vector2(200, 800)
		"vents":
			return sim.map.vents[0] + Vector2(0, 0)
	return Vector2(1200, 1200)


## Spawns one food item of the named type and returns its index.
static func put_food(sim: Sim, kind: String, p: Vector2) -> int:
	return sim.food.spawn(Content.food_index[kind], p, true)


## Gives an organism every non-viral mutation without paying (ignores prerequisites on purpose).
static func grant_all(o: Organism, include_viral: bool = false) -> void:
	for m in Content.mutation_ids:
		if include_viral or Content.mutations[m]["rarity"] != "viral":
			Evolution.grant(o, m)


## Rebuilds the spatial grid after tests moved organisms around by hand.
static func regrid(sim: Sim) -> void:
	sim._rebuild_grid()


static func is_num_ok(v: float) -> bool:
	return not is_nan(v) and not is_inf(v)


## All cell types, each once, as a connected blob (core in the middle).
static func all_types_cells() -> Array:
	var out: Array = [[0, 0, "core"]]
	var i: int = 0
	for t in Content.cell_ids:
		if t == "core":
			continue
		var h: Vector2i = Hex.ring(1)[i % 6] if i < 6 else Hex.ring(2)[i - 6]
		out.append([h.x, h.y, t])
		i += 1
	return out
