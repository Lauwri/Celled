class_name ServerStore
extends RefCounted
## Server-side leaderboards and director replays (public names only; internal keys never leave).

const BOARD_FILE: String = "boards.json"
const BOARD_VERSION: int = 1
const MAX_ROWS: int = 100
const MAX_REPLAYS: int = 200

var boards: Dictionary = {"deathmatch_wins": [], "deathmatch_score": [], "coop_score": []}
var dirty: bool = false


func load_file() -> void:
	var r: Dictionary = Store.load_json(BOARD_FILE, BOARD_VERSION)
	if r["ok"] and r["data"].get("boards") is Dictionary:
		for b in Protocol.BOARDS:
			var rows: Variant = r["data"]["boards"].get(b, [])
			boards[b] = rows if rows is Array else []


func save() -> void:
	if dirty and Store.save_json(BOARD_FILE, {"boards": boards}, BOARD_VERSION):
		dirty = false


## Rows for clients: {name, score, detail, date}. Internal keys are removed.
func rows(board: String) -> Array:
	var out: Array = []
	for r in boards.get(board, []):
		out.append({"name": r["name"], "score": r["score"], "detail": r["detail"], "date": r["date"]})
	return out


func _today() -> String:
	return Time.get_datetime_string_from_system(true).left(10)


## Adds to a running total (wins) or keeps the best value (scores), then trims to the top rows.
func submit(board: String, key: String, pname: String, score: float, detail: String, accumulate: bool) -> void:
	if not boards.has(board):
		return
	var list: Array = boards[board]
	var row: Dictionary = {}
	for r in list:
		if r["key"] == key:
			row = r
			break
	if row.is_empty():
		row = {"key": key, "name": pname, "score": 0, "detail": "", "date": _today()}
		list.append(row)
	row["name"] = pname
	if accumulate:
		row["score"] = int(row["score"]) + int(score)
		row["detail"] = detail
		row["date"] = _today()
	elif int(score) > int(row["score"]):
		row["score"] = int(score)
		row["detail"] = detail
		row["date"] = _today()
	list.sort_custom(func(a, b): return int(a["score"]) > int(b["score"]))
	if list.size() > MAX_ROWS:
		list.resize(MAX_ROWS)
	dirty = true


static func valid_replay_id(id: String) -> bool:
	if id.length() != 16:
		return false
	for i in 16:
		var c: int = id.unicode_at(i)
		if not ((c >= 48 and c <= 57) or (c >= 97 and c <= 102)):
			return false
	return true


## Stores a replay and trims old ones. Returns the id, "" when too large or not writable.
func save_replay(bytes: PackedByteArray) -> String:
	if bytes.size() > Protocol.MAX_REPLAY_BYTES or bytes.size() < 32:
		return ""
	var id: String = "%08x" % int(Time.get_unix_time_from_system())
	id += Crypto.new().generate_random_bytes(4).hex_encode()
	if not Store.write_bytes("replays/%s.orpl" % id, bytes):
		return ""
	var files: Array = Store.list("replays")
	files.sort()
	while files.size() > MAX_REPLAYS:
		Store.delete("replays/%s" % String(files.pop_front()))
	return id


func load_replay(id: String) -> PackedByteArray:
	if not valid_replay_id(id):
		return PackedByteArray()
	return Store.read_bytes("replays/%s.orpl" % id)
