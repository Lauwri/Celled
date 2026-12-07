extends TestCase
## Genome encoding, validation and naming.


func _random_genome(rng: RandomNumberGenerator, max_cells: int = 40) -> Genome:
	var g := Genome.new()
	var cells: Dictionary = {Vector2i.ZERO: "core"}
	var target: int = 1 + rng.randi() % max_cells
	var types: Array = Content.cell_ids.duplicate()
	types.erase("core")
	var guard: int = 0
	while cells.size() < target and guard < 2000:
		guard += 1
		var keys: Array = cells.keys()
		var base: Vector2i = keys[rng.randi() % keys.size()]
		var h: Vector2i = base + Hex.DIRS[rng.randi() % 6]
		if not cells.has(h):
			cells[h] = types[rng.randi() % types.size()]
	for h in cells:
		g.cells.append([h.x, h.y, cells[h]])
	var ids: Array = Content.mutation_ids.duplicate()
	ids.shuffle()
	for i in rng.randi() % 30:
		g.mutations.append(ids[i])
	g.hue = float(rng.randi() % 256) / 255.0
	g.seed = rng.randi() & 0xFFFF
	if rng.randf() < 0.5:
		g.loadout = ["burst", "jet"]
	return g


func test_roundtrip_many_random_genomes() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 2024
	for i in 150:
		var g: Genome = _random_genome(rng)
		eq(g.validate(), "", "generator produces valid genomes")
		var code: String = g.encode()
		ok(code.begins_with("OG1-"), "prefix")
		var r: Dictionary = Genome.decode(code)
		if not ok(bool(r["ok"]), "decode #%d: %s (len %d)" % [i, r["error"], code.length()]):
			continue
		var d: Genome = r["genome"]
		eq(d.cells, g.cells, "cells")
		eq(d.mutations, g.mutations, "mutations keep their order")
		eq(d.seed, g.seed)
		near(d.hue, g.hue, 1.0 / 255.0 + 1e-6)
		# decoding is case, whitespace and I/O/L tolerant
		var sloppy: String = code.to_lower().replace("-", " - ")
		ok(bool(Genome.decode(sloppy)["ok"]), "lowercase and spaces accepted")


func test_roundtrip_edge_genomes() -> void:
	var single: Genome = Genome.primitive(0xBEEF, 0.25)
	var r: Dictionary = Genome.decode(single.encode())
	ok(bool(r["ok"]), str(r["error"]))
	eq(r["genome"].cells, [[0, 0, "core"]])
	# negative coordinates and the extreme legal range
	var g := Genome.new()
	g.cells = [[0, 0, "core"], [-1, 0, "structural"], [-1, -1, "structural"] , [0, -1, "structural"]]
	r = Genome.decode(g.encode())
	ok(bool(r["ok"]), str(r["error"]))
	eq(r["genome"].cells, g.cells)
	# a maximum-sized player genome (48 cells, every non-viral mutation) must survive a share-code roundtrip
	var big := Genome.new()
	big.cells = [[0, 0, "core"]]
	var hs: Array[Vector2i] = []
	for rr in range(1, 5):
		hs.append_array(Hex.ring(rr))
	for i in 47:
		big.cells.append([hs[i].x, hs[i].y, "structural"])
	for m in Content.mutation_ids:
		big.mutations.append(m)
	eq(big.validate(), "")
	var code: String = big.encode()
	r = Genome.decode(code)
	ok(bool(r["ok"]), "48 cells + every mutation (%d chars): %s" % [code.length(), r["error"]])


func test_corrupted_codes_are_rejected() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	var g: Genome = _random_genome(rng, 12)
	var code: String = g.encode()
	var body_start: int = code.find("-") + 1
	var tested: int = 0
	var accepted_different: int = 0
	var accepted_same: int = 0
	var alphabet: String = Genome.ALPHABET
	for i in range(body_start, code.length()):
		if code[i] == "-":
			continue
		for rep in 3:
			var ch: String = alphabet[rng.randi() % alphabet.length()]
			if ch == code[i]:
				continue
			var bad: String = code.substr(0, i) + ch + code.substr(i + 1)
			tested += 1
			var r: Dictionary = Genome.decode(bad)
			if bool(r["ok"]):
				var d: Genome = r["genome"]
				if d.cells == g.cells and d.mutations == g.mutations and d.seed == g.seed:
					accepted_same += 1   # only possible when the flipped bits are padding
				else:
					accepted_different += 1
	gt(tested, 100.0)
	eq(accepted_different, 0, "a corrupted code must never decode to a different genome (%d/%d slipped through)" % [accepted_different, tested])
	lt(accepted_same, 4.0, "only padding bits may be ignored")


func test_garbage_and_truncated_codes_rejected() -> void:
	var g: Genome = _random_genome(RandomNumberGenerator.new(), 10)
	var code: String = g.encode()
	for bad in ["", "OG1-", "hello", "OG1-AAAA", "OG2-" + code.substr(4), "XX1-" + code.substr(4), code.substr(0, code.length() - 7), code + "ZZZZ", "OG1-" + "!!!!-!!!!", "OG1-" + "0".repeat(800)]:
		var r: Dictionary = Genome.decode(bad)
		ok(not bool(r["ok"]), "rejected: '%s'" % bad.left(30))
		ok(String(r["error"]) != "", "has an error message")
	# truncation at every length
	for n in range(0, code.length() - 1):
		ok(not bool(Genome.decode(code.substr(0, n))["ok"]), "truncated to %d chars must fail" % n)


func test_validate_rejects_invalid_genomes() -> void:
	var g := Genome.new()
	eq(g.validate(), "no cells")
	g.cells = [[0, 0, "structural"], [1, 0, "structural"]]
	eq(g.validate(), "no vital cell")
	g.cells = [[0, 0, "core"], [3, 0, "structural"]]
	eq(g.validate(), "disconnected cells")
	g.cells = [[0, 0, "core"], [0, 0, "structural"]]
	eq(g.validate(), "overlapping cells")
	g.cells = [[0, 0, "core"], [1, 0, "blob"]]
	eq(g.validate(), "unknown cell type")
	g.cells = [[0, 0, "core"], [40, 0, "structural"]]
	eq(g.validate(), "cell out of range")
	g.cells = [[0, 0, "core"]]
	g.mutations = ["nonexistent"]
	eq(g.validate(), "unknown mutation")
	g.mutations = ["cilia", "cilia"]
	eq(g.validate(), "duplicate mutation")
	g.mutations = []
	g.loadout = ["fly"]
	eq(g.validate(), "unknown ability")
	g.loadout = []
	var big := Genome.new()
	for i in 97:
		big.cells.append([i % 30, i / 30, "core"])
	eq(big.validate(), "too many cells")
	var many := Genome.primitive(1, 0.5)
	for i in 65:
		many.mutations.append("m%d" % i)
	eq(many.validate(), "too many mutations")
	var strict := Genome.primitive(1, 0.5)
	strict.mutations = ["chitin_armor", "elastic_membrane"]
	eq(strict.validate(false), "")
	eq(strict.validate(true), "incompatible mutations")
	var locked := Genome.new()
	locked.cells = [[0, 0, "core"], [1, 0, "photosynthetic"]]
	eq(locked.validate(false), "")
	eq(locked.validate(true), "cell type not unlocked by mutations")
	locked.mutations = ["photosynthesis"]
	eq(locked.validate(true), "")


func test_decode_never_returns_invalid_genome() -> void:
	# hand-craft a structurally broken but checksum-correct payload: disconnected cells
	var g := Genome.new()
	g.cells = [[0, 0, "core"], [5, 5, "structural"]]
	var r: Dictionary = Genome.decode(g.encode())
	ok(not bool(r["ok"]), "decode validates what it decoded")
	eq(r["error"], "disconnected cells")
	var h := Genome.new()
	h.cells = [[0, 0, "structural"]]
	ok(not bool(Genome.decode(h.encode())["ok"]), "coreless genome rejected on import")


func test_species_names_deterministic() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var names: Dictionary = {}
	for i in 60:
		var g: Genome = _random_genome(rng, 14)
		var n1: String = g.species_name()
		var n2: String = g.copy().species_name()
		eq(n1, n2, "same genome, same name")
		ok(n1.find(" ") > 0, "binomial format: %s" % n1)
		var rt: Genome = Genome.decode(g.encode())["genome"]
		eq(rt.species_name(), n1, "name survives the share code")
		names[n1] = true
	gt(names.size(), 30.0, "names are varied (%d distinct of 60)" % names.size())
	eq(Genome.primitive(1, 0.1).species_name(), Genome.primitive(99, 0.9).species_name(), "name depends on biology only")


func test_copy_is_deep() -> void:
	var g := Genome.primitive(1, 0.5)
	g.mutations.append("cilia")
	var c: Genome = g.copy()
	c.cells.append([1, 0, "structural"])
	c.cells[0][2] = "storage"
	c.mutations.append("flagella")
	eq(g.cells.size(), 1)
	eq(g.cells[0][2], "core")
	eq(g.mutations, ["cilia"])


func test_dict_roundtrip_through_json() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 8
	for i in 20:
		var g: Genome = _random_genome(rng, 20)
		var txt: String = JSON.stringify(g.to_dict())
		var d: Genome = Genome.from_dict(JSON.parse_string(txt))
		eq(d.cells, g.cells)
		eq(d.mutations, g.mutations)
		eq(d.loadout, g.loadout)
		eq(d.seed, g.seed)
	var junk: Genome = Genome.from_dict({"cells": [1, "x", [1], [0, 0, "core"]], "mutations": [5], "hue": 99.0})
	eq(junk.cells, [[0, 0, "core"]], "malformed entries skipped")
	near(junk.hue, 1.0, 0.0001, "hue clamped")
