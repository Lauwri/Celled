class_name Protocol
extends RefCounted
## Wire protocol. One binary frame = u8 type + payload. Control messages carry a small UTF-8 JSON
## object that is validated field by field (see SCHEMAS); the hot messages (INPUT, SNAPSHOT,
## REPLAY_CHUNK) are compact binary. Nothing here knows which transport carries the frames.

const PROTOCOL_VERSION: int = 1
const MAX_CLIENT_FRAME: int = 4096
const MAX_SERVER_FRAME: int = 262144
const REPLAY_CHUNK_BYTES: int = 60000
const MAX_REPLAY_BYTES: int = 8 * 1024 * 1024
const NAME_MAX: int = 16
const PASSWORD_MIN: int = 8
const PASSWORD_MAX: int = 64

# ---- client -> server
const HELLO: int = 1
const LOGIN: int = 2
const REGISTER: int = 3
const LOGOUT: int = 4
const QUICK: int = 5
const LOBBY_CREATE: int = 6
const LOBBY_JOIN: int = 7
const LOBBY_LEAVE: int = 8
const LOBBY_READY: int = 9
const LOBBY_START: int = 10
const LOBBY_LIST: int = 11
const INPUT: int = 12
const ACTION: int = 13
const PING: int = 14
const BOARD: int = 15
const REPLAY_GET: int = 16
const LEAVE_MATCH: int = 17
const RESYNC: int = 18

# ---- server -> client
const WELCOME: int = 64
const ERROR: int = 65
const LOBBY: int = 66
const LOBBIES: int = 67
const MATCH_START: int = 68
const SNAPSHOT: int = 69
const NOTICE: int = 70
const MATCH_END: int = 71
const PONG: int = 72
const BOARD_DATA: int = 73
const REPLAY_CHUNK: int = 74
const ACCOUNT: int = 75
const KICK: int = 76

const MODES: Array = ["deathmatch", "coop"]
const BOARDS: Array = ["deathmatch_wins", "deathmatch_score", "coop_score"]
const ACTIONS: Array = ["evolve", "divide", "edit", "loadout", "reproduce", "bond", "unbond", "transfer", "spectate"]
const SNAP_HEADER: int = 1 + 4 + 24 + 1   # type, ack, six floats, flags
const FLAG_ALIVE: int = 1
const FLAG_SPECTATING: int = 2           # followed by i32 spectated organism id

const CODE_ALPHABET: String = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
const CODE_LEN: int = 6

static var _checksum: String = ""

## Field spec: [kind, min, max, required]. kinds: s string(len) i int n number b bool e enum(min=Array) a string array(max count)
const SCHEMAS: Dictionary = {
	1: {"proto": ["i", 0, 100000, true], "content": ["s", 1, 64, true], "name": ["s", 0, 40, false], "token": ["s", 64, 64, false], "hue": ["n", 0.0, 1.0, false]},
	2: {"name": ["s", 1, 40, true], "password": ["s", 1, 128, true]},
	3: {"name": ["s", 1, 40, true], "password": ["s", 1, 128, true]},
	4: {},
	5: {"mode": ["e", ["deathmatch", "coop"], 0, true]},
	6: {"mode": ["e", ["deathmatch", "coop"], 0, true], "private": ["b", 0, 0, false]},
	7: {"code": ["s", 6, 6, true]},
	8: {},
	9: {"ready": ["b", 0, 0, true]},
	10: {},
	11: {"mode": ["e", ["deathmatch", "coop", ""], 0, false]},
	14: {"t": ["n", 0.0, 1.0e12, true]},
	15: {"board": ["e", ["deathmatch_wins", "deathmatch_score", "coop_score"], 0, true]},
	16: {"id": ["s", 16, 16, true]},
	17: {},
	18: {},
}

const ACTION_SCHEMAS: Dictionary = {
	"evolve": {"m": ["s", 1, 40, true]},
	"divide": {"type": ["s", 1, 40, true], "q": ["i", -30, 30, false], "r": ["i", -30, 30, false], "auto": ["b", 0, 0, false]},
	"edit": {"op": ["e", ["convert", "prune"], 0, true], "q": ["i", -30, 30, true], "r": ["i", -30, 30, true], "type": ["s", 0, 40, false]},
	"loadout": {"ids": ["a", 0, 6, true]},
	"reproduce": {},
	"bond": {"target": ["i", 0, 2147483647, true]},
	"unbond": {},
	"transfer": {"target": ["i", 0, 2147483647, true], "res": ["e", ["energy", "biomass", "dna"], 0, true], "amount": ["n", 0.0, 100000.0, true]},
	"spectate": {"dir": ["i", -1, 1, false]},
}


# ---------------------------------------------------------------- encoding

static func encode_json(type: int, d: Dictionary) -> PackedByteArray:
	var out := PackedByteArray([type])
	out.append_array(JSON.stringify(d).to_utf8_buffer())
	return out


static func encode_input(seq: int, move: Vector2, bits: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(8)
	b[0] = INPUT
	b.encode_u32(1, seq & 0xFFFFFFFF)
	b.encode_s8(5, clampi(int(round(move.x * 127.0)), -127, 127))
	b.encode_s8(6, clampi(int(round(move.y * 127.0)), -127, 127))
	b[7] = bits & 255
	return b


## `motion` = [pos, vel, push] of the receiving player's organism (authoritative).
static func encode_snapshot(ack_seq: int, motion: Array, flags: int, spectate_id: int, blob: PackedByteArray) -> PackedByteArray:
	var b := StreamPeerBuffer.new()
	b.put_u8(SNAPSHOT)
	b.put_u32(ack_seq & 0xFFFFFFFF)
	for v in motion:
		b.put_float((v as Vector2).x)
		b.put_float((v as Vector2).y)
	b.put_u8(flags)
	if flags & FLAG_SPECTATING:
		b.put_32(spectate_id)
	b.put_data(blob)
	return b.data_array


static func encode_replay_chunk(id: String, index: int, total: int, data: PackedByteArray) -> PackedByteArray:
	var b := PackedByteArray([REPLAY_CHUNK])
	var raw: PackedByteArray = id.to_ascii_buffer()
	raw.resize(16)
	b.append_array(raw)
	var h := PackedByteArray()
	h.resize(4)
	h.encode_u16(0, index)
	h.encode_u16(2, total)
	b.append_array(h)
	b.append_array(data)
	return b


# ---------------------------------------------------------------- decoding

## Validates one client frame. Returns {ok, type, d, why}. Hot messages return their fields in `d`.
static func decode_client(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() == 0:
		return {"ok": false, "why": "empty"}
	if bytes.size() > MAX_CLIENT_FRAME:
		return {"ok": false, "why": "oversized", "big": true}
	var t: int = bytes[0]
	if t == INPUT:
		if bytes.size() != 8:
			return {"ok": false, "why": "bad input"}
		var mv := Vector2(maxi(bytes.decode_s8(5), -127) / 127.0, maxi(bytes.decode_s8(6), -127) / 127.0)
		return {"ok": true, "type": t, "d": {"seq": bytes.decode_u32(1), "move": mv.limit_length(1.0), "bits": bytes[7] & 7}}
	if not SCHEMAS.has(t) and t != ACTION:
		return {"ok": false, "why": "unknown type"}
	var raw: Variant = parse_json(bytes.slice(1))
	if raw == null:
		if SCHEMAS.get(t, {}).is_empty() and bytes.size() == 1:
			return {"ok": true, "type": t, "d": {}}
		return {"ok": false, "why": "bad json"}
	if not (raw is Dictionary):
		return {"ok": false, "why": "not an object"}
	if t == ACTION:
		var a: Variant = (raw as Dictionary).get("a")
		if not (a is String) or not ACTION_SCHEMAS.has(a):
			return {"ok": false, "why": "bad action"}
		var r: Dictionary = clean(raw, ACTION_SCHEMAS[a])
		if not r["ok"]:
			return r
		r["d"]["a"] = a
		r["type"] = t
		return r
	var res: Dictionary = clean(raw, SCHEMAS[t])
	res["type"] = t
	return res


## Parses a UTF-8 JSON payload strictly. Returns null on any problem (also for an empty payload).
static func parse_json(payload: PackedByteArray) -> Variant:
	if payload.size() == 0:
		return null
	var text: String = payload.get_string_from_utf8()
	if text.to_utf8_buffer() != payload:
		return null
	var j := JSON.new()
	if j.parse(text) != OK:
		return null
	return j.data


## Field-by-field validation against a schema. Unknown fields are dropped.
static func clean(src: Dictionary, schema: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for k in schema:
		var spec: Array = schema[k]
		var kind: String = spec[0]
		if not src.has(k):
			if spec[3]:
				return {"ok": false, "why": "missing %s" % k}
			continue
		var v: Variant = src[k]
		match kind:
			"s":
				if not (v is String) or v.length() < int(spec[1]) or v.length() > int(spec[2]):
					return {"ok": false, "why": "bad %s" % k}
				for i in v.length():
					var c: int = v.unicode_at(i)
					if c < 32 or c == 127:
						return {"ok": false, "why": "bad %s" % k}
				out[k] = v
			"i":
				if not (v is float or v is int) or not is_finite(float(v)) or float(v) != floorf(float(v)):
					return {"ok": false, "why": "bad %s" % k}
				if float(v) < float(spec[1]) or float(v) > float(spec[2]):
					return {"ok": false, "why": "bad %s" % k}
				out[k] = int(v)
			"n":
				if not (v is float or v is int) or not is_finite(float(v)) or float(v) < float(spec[1]) or float(v) > float(spec[2]):
					return {"ok": false, "why": "bad %s" % k}
				out[k] = float(v)
			"b":
				if not (v is bool):
					return {"ok": false, "why": "bad %s" % k}
				out[k] = v
			"e":
				if not (v is String) or not (spec[1] as Array).has(v):
					return {"ok": false, "why": "bad %s" % k}
				out[k] = v
			"a":
				if not (v is Array) or (v as Array).size() > int(spec[2]):
					return {"ok": false, "why": "bad %s" % k}
				var arr: Array = []
				for item in v:
					if not (item is String) or item.length() < 1 or item.length() > 40:
						return {"ok": false, "why": "bad %s" % k}
					arr.append(item)
				out[k] = arr
	return {"ok": true, "d": out}


## Server -> client JSON message. Returns {ok, type, d}.
static func decode_server_json(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() < 2 or bytes.size() > MAX_SERVER_FRAME:
		return {"ok": false}
	var raw: Variant = parse_json(bytes.slice(1))
	if not (raw is Dictionary):
		return {"ok": false}
	return {"ok": true, "type": bytes[0], "d": raw}


## Returns {ok, ack, pos, vel, push, flags, spectate, blob}.
static func decode_snapshot(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() < SNAP_HEADER + 16 or bytes.size() > MAX_SERVER_FRAME or bytes[0] != SNAPSHOT:
		return {"ok": false}
	var flags: int = bytes[SNAP_HEADER - 1]
	var off: int = SNAP_HEADER
	var spec: int = -1
	if flags & FLAG_SPECTATING:
		if bytes.size() < off + 4 + 16:
			return {"ok": false}
		spec = bytes.decode_s32(off)
		off += 4
	var f: Array = []
	for i in 6:
		var x: float = bytes.decode_float(5 + i * 4)
		if not is_finite(x) or absf(x) > 1.0e6:
			return {"ok": false}
		f.append(x)
	return {"ok": true, "ack": bytes.decode_u32(1), "pos": Vector2(f[0], f[1]), "vel": Vector2(f[2], f[3]), "push": Vector2(f[4], f[5]),
		"flags": flags, "spectate": spec, "blob": bytes.slice(off)}


static func decode_replay_chunk(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() < 21 or bytes.size() > MAX_SERVER_FRAME or bytes[0] != REPLAY_CHUNK:
		return {"ok": false}
	return {"ok": true, "id": bytes.slice(1, 17).get_string_from_ascii(), "index": bytes.decode_u16(17), "total": bytes.decode_u16(19), "data": bytes.slice(21)}


# ---------------------------------------------------------------- helpers

## Checksum of everything that influences simulation results (client and server must agree).
static func content_checksum() -> String:
	if _checksum != "":
		return _checksum
	Content.ensure()
	var parts: Array = [Content.balance, Content.cells, Content.mutations, Content.abilities, Content.viruses, Content.biomes, Content.events, Content.species, Content.bosses, Content.challenges]
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	for p in parts:
		ctx.update(JSON.stringify(p, "", true).to_utf8_buffer())
	_checksum = ctx.finish().hex_encode().left(16)
	return _checksum


## Whole-number floats back to ints (JSON has a single number type).
static func intify(v: Variant) -> Variant:
	if v is Dictionary:
		var out: Dictionary = {}
		for k in v:
			out[k] = intify(v[k])
		return out
	if v is Array:
		var arr: Array = []
		for e in v:
			arr.append(intify(e))
		return arr
	if v is float and is_finite(v) and v == floorf(v) and absf(v) < 9.0e15:
		return int(v)
	return v


static func valid_code(code: String) -> bool:
	if code.length() != CODE_LEN:
		return false
	for i in code.length():
		if CODE_ALPHABET.find(code[i]) < 0:
			return false
	return true


static func is_loopback(address: String) -> bool:
	var a: String = address.strip_edges().to_lower()
	return a == "127.0.0.1" or a == "::1" or a == "localhost" or a == "[::1]" or a.begins_with("127.") or a == "::ffff:127.0.0.1"


## Host part of a ws:// or wss:// URL (no port).
static func url_host(url: String) -> String:
	var rest: String = url.substr(url.find("://") + 3) if url.contains("://") else url
	var slash: int = rest.find("/")
	if slash >= 0:
		rest = rest.left(slash)
	if rest.begins_with("["):
		var close: int = rest.find("]")
		return rest.left(close + 1) if close > 0 else rest
	var colon: int = rest.rfind(":")
	return rest.left(colon) if colon >= 0 else rest


## Session tokens are 64 lower-case hex characters. Shared by client and server.
static func valid_token_format(t: String) -> bool:
	if t.length() != 64:
		return false
	for i in 64:
		var c: int = t.unicode_at(i)
		if not ((c >= 48 and c <= 57) or (c >= 97 and c <= 102)):
			return false
	return true


## Server replay ids are 16 lower-case hex characters.
static func valid_replay_id(id: String) -> bool:
	if id.length() != 16:
		return false
	for i in 16:
		var c: int = id.unicode_at(i)
		if not ((c >= 48 and c <= 57) or (c >= 97 and c <= 102)):
			return false
	return true
