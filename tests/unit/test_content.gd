extends TestCase
## Content database sanity.


func test_definitions_validate() -> void:
	var errs: Array = Content.validate()
	eq(errs, [], "content definition problems")


func test_minimum_content_counts() -> void:
	Content.ensure()
	ok(Content.cell_ids.size() >= 12, "at least 12 cell types")
	var non_viral: int = 0
	for m in Content.mutation_ids:
		if Content.mutations[m]["rarity"] != "viral":
			non_viral += 1
	ok(non_viral >= 40, "at least 40 obtainable mutations, got %d" % non_viral)
	ok(Content.biome_ids.size() >= 4, "four biomes")
	ok(Content.species_ids.size() >= 15, "fifteen AI archetypes")
	ok(Content.boss_ids.size() >= 5, "five bosses")
	ok(Content.virus_ids.size() >= 4, "four virus categories")


func test_mutation_code_hashes_are_unique() -> void:
	var seen: Dictionary = {}
	for m in Content.mutation_ids:
		var h: int = Genome.fnv16(m)
		ok(not seen.has(h), "hash collision between %s and %s" % [m, seen.get(h, "")])
		seen[h] = m
