class_name Genome
extends RefCounted
## Heritable description of an organism: cell blueprint + mutations. Serialises to a compact share code.

const CODE_VERSION: int = 1
const CODE_PREFIX: String = "OG"
const ALPHABET: String = "0123456789ABCDEFGHJKMNPQRSTVWXYZ" # Crockford base32
const MAX_CELLS: int = 96
const MAX_MUTATIONS: int = 64

var cells: Array = []       # blueprint entries [q, r, type]
var mutations: Array = []   # mutation ids in acquisition order
var loadout: Array = []     # equipped active abilities (max 3); empty = automatic
var hue: float = 0.5
var seed: int = 0


static func primitive(p_seed: int, p_hue: float) -> Genome:
	var g := Genome.new()
	g.cells = [[0, 0, "core"]]
	g.seed = p_seed
	g.hue = p_hue
	return g


func copy() -> Genome:
	var g := Genome.new()
	g.cells = cells.duplicate(true)
	g.mutations = mutations.duplicate()
	g.loadout = loadout.duplicate()
	g.hue = hue
	g.seed = seed
	return g


func has(mutation: String) -> bool:
	return mutations.has(mutation)


func blueprint_map() -> Dictionary:
	var m: Dictionary = {}
	for c in cells:
		m[Vector2i(int(c[0]), int(c[1]))] = String(c[2])
	return m


func type_counts() -> Dictionary:
	var m: Dictionary = {}
	for c in cells:
		m[c[2]] = int(m.get(c[2], 0)) + 1
	return m


func to_dict() -> Dictionary:
	return {"v": CODE_VERSION, "cells": cells.duplicate(true), "mutations": mutations.duplicate(), "loadout": loadout.duplicate(), "hue": hue, "seed": seed}


static func from_dict(d: Dictionary) -> Genome:
	var g := Genome.new()
	for c in d.get("cells", []):
		if c is Array and c.size() >= 3:
			g.cells.append([int(c[0]), int(c[1]), String(c[2])])
	for m in d.get("mutations", []):
		g.mutations.append(String(m))
	for a in d.get("loadout", []):
		g.loadout.append(String(a))
	g.hue = clampf(float(d.get("hue", 0.5)), 0.0, 1.0)
	g.seed = int(d.get("seed", 0))
	return g


## Returns "" when the genome is structurally legal, otherwise the reason.
## `strict` additionally enforces mutation prerequisites/exclusions (used for competitive imports).
func validate(strict: bool = false, max_cells: int = MAX_CELLS) -> String:
	Content.ensure()
	if cells.is_empty():
		return "no cells"
	if cells.size() > max_cells:
		return "too many cells"
	if mutations.size() > MAX_MUTATIONS:
		return "too many mutations"
	var seen: Dictionary = {}
	var has_core: bool = false
	for c in cells:
		if not Content.cells.has(c[2]):
			return "unknown cell type"
		var hh := Vector2i(int(c[0]), int(c[1]))
		if absi(hh.x) > 31 or absi(hh.y) > 31:
			return "cell out of range"
		if seen.has(hh):
			return "overlapping cells"
		seen[hh] = true
		if Content.cells[c[2]].get("vital", false):
			has_core = true
	if not has_core:
		return "no vital cell"
	if not Hex.connected(seen.keys()):
		return "disconnected cells"
	var mseen: Dictionary = {}
	for m in mutations:
		if not Content.mutations.has(m):
			return "unknown mutation"
		if mseen.has(m):
			return "duplicate mutation"
		mseen[m] = true
	if strict:
		for m in mutations:
			var md: Dictionary = Content.mutations[m]
			if md["rarity"] == "viral":
				continue
			for ex in md["excludes"]:
				if mseen.has(ex):
					return "incompatible mutations"
		for c in cells:
			var req: Array = Content.cells[c[2]].get("requires_any", [])
			if req.is_empty():
				continue
			var ok: bool = false
			for r in req:
				if mseen.has(r):
					ok = true
					break
			if not ok:
				return "cell type not unlocked by mutations"
	for a in loadout:
		if not Content.abilities.has(a):
			return "unknown ability"
	return ""


static func fnv16(s: String) -> int:
	var hsh: int = 2166136261
	for byte in s.to_utf8_buffer():
		hsh = ((hsh ^ byte) * 16777619) & 0xFFFFFFFF
	return (hsh ^ (hsh >> 16)) & 0xFFFF


static func _crc16(bytes: PackedByteArray) -> int:
	var hsh: int = 2166136261
	for byte in bytes:
		hsh = ((hsh ^ byte) * 16777619) & 0xFFFFFFFF
	return (hsh ^ (hsh >> 16)) & 0xFFFF


## Compact, versioned share code. Contains only biological data, never player information.
func encode() -> String:
	var bytes := PackedByteArray()
	bytes.append(CODE_VERSION)
	bytes.append(int(round(hue * 255.0)))
	bytes.append(seed & 0xFF)
	bytes.append((seed >> 8) & 0xFF)
	bytes.append(cells.size())
	for c in cells:
		bytes.append(int(c[0]) + 32)
		bytes.append(int(c[1]) + 32)
		bytes.append(Content.cell_ids.find(c[2]))
	bytes.append(mutations.size())
	for m in mutations:
		var hs: int = fnv16(m)
		bytes.append(hs & 0xFF)
		bytes.append(hs >> 8)
	var crc: int = _crc16(bytes)
	bytes.append(crc & 0xFF)
	bytes.append(crc >> 8)
	var out: String = ""
	var acc: int = 0
	var bits: int = 0
	for byte in bytes:
		acc = (acc << 8) | byte
		bits += 8
		while bits >= 5:
			bits -= 5
			out += ALPHABET[(acc >> bits) & 31]
		acc &= (1 << bits) - 1
	if bits > 0:
		out += ALPHABET[(acc << (5 - bits)) & 31]
	var grouped: String = ""
	for i in out.length():
		if i > 0 and i % 5 == 0:
			grouped += "-"
		grouped += out[i]
	return "%s%d-%s" % [CODE_PREFIX, CODE_VERSION, grouped]


## Decodes and validates a share code. Returns {ok, genome, error}.
static func decode(code: String) -> Dictionary:
	Content.ensure()
	var s: String = code.strip_edges().to_upper().replace(" ", "")
	if s.length() > 700:
		return {"ok": false, "error": "code too long"}
	var head: String = "%s%d-" % [CODE_PREFIX, CODE_VERSION]
	if not s.begins_with(CODE_PREFIX):
		return {"ok": false, "error": "not an ORIGIN genome code"}
	if not s.begins_with(head):
		return {"ok": false, "error": "unsupported genome code version"}
	s = s.substr(head.length()).replace("-", "").replace("O", "0").replace("I", "1").replace("L", "1")
	var bytes := PackedByteArray()
	var acc: int = 0
	var bits: int = 0
	for ch in s:
		var v: int = ALPHABET.find(ch)
		if v < 0:
			return {"ok": false, "error": "invalid character in code"}
		acc = (acc << 5) | v
		bits += 5
		if bits >= 8:
			bits -= 8
			bytes.append((acc >> bits) & 0xFF)
			acc &= (1 << bits) - 1
	if bytes.size() < 10:
		return {"ok": false, "error": "code too short"}
	var crc: int = bytes[bytes.size() - 2] | (bytes[bytes.size() - 1] << 8)
	var body: PackedByteArray = bytes.slice(0, bytes.size() - 2)
	if _crc16(body) != crc:
		return {"ok": false, "error": "checksum mismatch (typo?)"}
	var g := Genome.new()
	var p: int = 0
	if body[p] != CODE_VERSION:
		return {"ok": false, "error": "unsupported genome code version"}
	p += 1
	g.hue = body[p] / 255.0
	p += 1
	g.seed = body[p] | (body[p + 1] << 8)
	p += 2
	var n: int = body[p]
	p += 1
	if n < 1 or n > MAX_CELLS or p + n * 3 >= body.size():
		return {"ok": false, "error": "corrupt cell data"}
	for _i in n:
		var ti: int = body[p + 2]
		if ti >= Content.cell_ids.size():
			return {"ok": false, "error": "unknown cell type"}
		g.cells.append([body[p] - 32, body[p + 1] - 32, Content.cell_ids[ti]])
		p += 3
	var nm: int = body[p]
	p += 1
	if p + nm * 2 != body.size():
		return {"ok": false, "error": "corrupt mutation data"}
	var lookup: Dictionary = {}
	for mid in Content.mutation_ids:
		lookup[fnv16(mid)] = mid
	for _i in nm:
		var hs: int = body[p] | (body[p + 1] << 8)
		p += 2
		if not lookup.has(hs):
			return {"ok": false, "error": "unknown mutation (newer game version?)"}
		g.mutations.append(lookup[hs])
	var err: String = g.validate(false)
	if err != "":
		return {"ok": false, "error": err}
	return {"ok": true, "genome": g, "error": ""}


## Deterministic, memorable binomial name derived from what the organism is made of.
func species_name() -> String:
	Content.ensure()
	var parts: Dictionary = Content.name_parts
	if parts.is_empty():
		return "Protocyta simplex"
	var counts: Dictionary = type_counts()
	var keys: Array = counts.keys()
	keys.sort()
	var sig: String = ""
	for k in keys:
		sig += "%s%d" % [k, mini(int(counts[k]), 3)]
	var hsh: int = fnv16(sig) | (fnv16(sig + "x") << 16)
	var cat_score: Dictionary = {}
	for m in mutations:
		var cat: String = Content.mutations[m]["cat"]
		cat_score[cat] = int(cat_score.get(cat, 0)) + 1
	var best: String = "none"
	var best_n: int = 0
	for cat in cat_score.keys():
		if int(cat_score[cat]) > best_n:
			best_n = cat_score[cat]
			best = cat
	var pre: Array = parts["prefix"]
	var mid: Array = parts["mid"]
	var suf: Array = parts["suffix"]
	var eps: Array = parts["epithet"].get(best, parts["epithet"]["none"])
	var genus: String = String(pre[hsh % pre.size()]) + String(mid[(hsh >> 8) % mid.size()]) + String(suf[(hsh >> 16) % suf.size()])
	var mh: int = fnv16(",".join(mutations))
	return "%s %s" % [genus, eps[mh % eps.size()]]
