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
