class_name Cell
extends RefCounted
## One cellular unit of an organism. Lives on the organism's hex lattice.

var id: int = 0
var type: String = "core"
var h: Vector2i = Vector2i.ZERO      # lattice coordinate (connection topology)
var rest: Vector2 = Vector2.ZERO     # rest position in organism space
var off: Vector2 = Vector2.ZERO      # soft-body deformation offset (organism space)
var off_v: Vector2 = Vector2.ZERO
var wpos: Vector2 = Vector2.ZERO     # cached world position
var orient: float = 0.0              # outward-facing angle in organism space
var radius: float = 14.0
var hp: float = 1.0
var max_hp: float = 1.0
var upkeep: float = 0.0              # energy consumption per second
var cost: float = 0.0                # biomass invested
var mass: float = 1.0
var solid: bool = true               # collision property
var mutations: Array = []            # cell-scoped mutations (scars, viral marks)
var inf: Array = []                  # active infections: {v, phase, t, s}
var flash: float = 0.0               # recent-damage timer (presentation + AI)
var bite_cd: float = 0.0
var age: float = 0.0


func def() -> Dictionary:
	return Content.cells[type]


func abilities() -> Array:
	return Content.cells[type].get("abilities", [])


func infected() -> bool:
	return not inf.is_empty()


## 0 none, 1 incubating/dormant, 2 active
func infection_level() -> int:
	var lvl: int = 0
	for i in inf:
		lvl = maxi(lvl, 2 if int(i["phase"]) == 1 else 1)
	return lvl


func to_dict() -> Dictionary:
	return {"id": id, "t": type, "q": h.x, "r": h.y, "hp": snappedf(hp, 0.01), "inf": inf.duplicate(true), "mu": mutations.duplicate(), "age": snappedf(age, 0.1)}
