class_name Hex
extends RefCounted
## Axial hex-grid helpers. Organism cells live on a hex lattice in organism-local space.

const DIRS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(1, -1), Vector2i(0, -1), Vector2i(-1, 0), Vector2i(-1, 1), Vector2i(0, 1)]
const SQRT3: float = 1.7320508


static func to_local(h: Vector2i, spacing: float) -> Vector2:
	return Vector2(spacing * (h.x + h.y * 0.5), spacing * (SQRT3 * 0.5) * h.y)


static func dist(a: Vector2i, b: Vector2i) -> int:
	var dq: int = a.x - b.x
	var dr: int = a.y - b.y
	return (absi(dq) + absi(dr) + absi(dq + dr)) / 2


static func ring(radius: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if radius == 0:
		out.append(Vector2i.ZERO)
		return out
	var h: Vector2i = DIRS[4] * radius
	for i in 6:
		for _j in radius:
			out.append(h)
			h += DIRS[i]
	return out


## True when every hex in `set_keys` is reachable from the first one through neighbours.
static func connected(set_keys: Array) -> bool:
	if set_keys.size() <= 1:
		return true
	var all: Dictionary = {}
	for k in set_keys:
		all[k] = true
	var seen: Dictionary = {set_keys[0]: true}
	var stack: Array = [set_keys[0]]
	while not stack.is_empty():
		var h: Vector2i = stack.pop_back()
		for d in DIRS:
			var n: Vector2i = h + d
			if all.has(n) and not seen.has(n):
				seen[n] = true
				stack.append(n)
	return seen.size() == all.size()
