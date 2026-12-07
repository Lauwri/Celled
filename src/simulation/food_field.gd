class_name FoodField
extends RefCounted
## Pooled storage + uniform grid for thousands of food particles.

var size: float = 4096.0
var cell: float = 128.0
var cols: int = 32
var cap: int = 3000
var px := PackedFloat32Array()
var py := PackedFloat32Array()
var type := PackedByteArray()
var alive := PackedByteArray()
var gen := PackedInt32Array()      # bumps whenever a slot changes (network/replay delta tracking)
var free: Array[int] = []
var grid: Array = []
var count: int = 0
var type_count: Array[int] = []


func setup(p_size: float, p_cap: int) -> void:
	size = p_size
	cap = p_cap
	cell = Content.b("food_cell", 128.0)
	cols = int(ceil(size / cell))
	grid = []
	grid.resize(cols * cols)
	for i in grid.size():
		grid[i] = []
	type_count = []
	for _i in Content.foods.size():
		type_count.append(0)
	px.clear()
	py.clear()
	type.clear()
	alive.clear()
	gen.clear()
	free.clear()
	count = 0


func _gi(x: float, y: float) -> int:
	return clampi(int(y / cell), 0, cols - 1) * cols + clampi(int(x / cell), 0, cols - 1)


func spawn(t: int, p: Vector2, force: bool = false) -> int:
	if count >= cap and not (force and count < cap + 400):
		return -1
	p.x = clampf(p.x, 2.0, size - 2.0)
	p.y = clampf(p.y, 2.0, size - 2.0)
	var i: int
	if free.is_empty():
		i = px.size()
		px.append(p.x)
		py.append(p.y)
		type.append(t)
		alive.append(1)
		gen.append(1)
	else:
		i = free.pop_back()
		px[i] = p.x
		py[i] = p.y
		type[i] = t
		alive[i] = 1
		gen[i] += 1
	grid[_gi(p.x, p.y)].append(i)
	count += 1
	type_count[t] += 1
	return i


func remove(i: int) -> void:
	if alive[i] == 0:
		return
	alive[i] = 0
	gen[i] += 1
	grid[_gi(px[i], py[i])].erase(i)
	free.append(i)
	count -= 1
	type_count[type[i]] -= 1


func move(i: int, p: Vector2) -> void:
	var a: int = _gi(px[i], py[i])
	p.x = clampf(p.x, 2.0, size - 2.0)
	p.y = clampf(p.y, 2.0, size - 2.0)
	var b: int = _gi(p.x, p.y)
	px[i] = p.x
	py[i] = p.y
	gen[i] += 1
	if a != b:
		grid[a].erase(i)
		grid[b].append(i)


func pos(i: int) -> Vector2:
	return Vector2(px[i], py[i])


## Indices of food in every grid cell touched by the box around `p`. Caller filters by distance.
func query(p: Vector2, r: float) -> Array:
	var x0: int = clampi(int((p.x - r) / cell), 0, cols - 1)
	var x1: int = clampi(int((p.x + r) / cell), 0, cols - 1)
	var y0: int = clampi(int((p.y - r) / cell), 0, cols - 1)
	var y1: int = clampi(int((p.y + r) / cell), 0, cols - 1)
	if x0 == x1 and y0 == y1:
		return grid[y0 * cols + x0]
	var out: Array = []
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			out.append_array(grid[y * cols + x])
	return out


func count_in_cell(p: Vector2) -> int:
	return grid[_gi(p.x, p.y)].size()


func to_dict() -> Dictionary:
	var items: Array = []
	for i in px.size():
		if alive[i] == 1:
			items.append(int(type[i]))
			items.append(snappedf(px[i], 0.1))
			items.append(snappedf(py[i], 0.1))
	return {"items": items}


func load_dict(d: Dictionary) -> void:
	var items: Array = d.get("items", [])
	var i: int = 0
	while i + 2 < items.size():
		var t: int = int(items[i])
		if t >= 0 and t < Content.foods.size():
			spawn(t, Vector2(float(items[i + 1]), float(items[i + 2])), true)
		i += 3
