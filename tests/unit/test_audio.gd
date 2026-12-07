extends TestCase
## Procedural audio: stream synthesis sanity and headless-safe API use.


func _peak(s: AudioStreamWAV) -> int:
	var d: PackedByteArray = s.data
	var peak: int = 0
	for i in d.size() / 2:
		peak = maxi(peak, absi(d.decode_s16(i * 2)))
	return peak


func _make() -> AudioSys:
	var a := AudioSys.new()
	tree.root.add_child(a)
	return a


func test_all_sounds_synthesised() -> void:
	var a := AudioSys.new()  # not in tree: pure synthesis
	var t0: int = Time.get_ticks_usec()
	for n in AudioSys.sound_names():
		var s: AudioStreamWAV = a.stream(n)
		ok(s != null and s.data.size() > 0, "%s has data" % n)
		if s == null:
			continue
		eq(s.format, AudioStreamWAV.FORMAT_16_BITS, n)
		eq(s.stereo, false, n)
		var p: int = _peak(s)
		gt(p, 500.0, "%s not silent" % n)
		lt(p, 32767.0, "%s not clipped" % n)
	var ms: float = (Time.get_ticks_usec() - t0) / 1000.0
	print("[audio] %d sfx synthesised in %.1f ms" % [AudioSys.sound_names().size(), ms])
	a.free()


func test_sound_names_unique_and_complete() -> void:
	var names: Array = AudioSys.sound_names()
	eq(names.size(), 40, "sound count")
	var seen: Dictionary = {}
	for n in names:
		seen[n] = true
	eq(seen.size(), names.size(), "unique")
	for req in ["eat", "victory", "transition", "ability_mend", "ui_error"]:
		ok(seen.has(req), req)


func test_loops_and_total_synthesis_time() -> void:
	var a := AudioSys.new()
	var t0: int = Time.get_ticks_usec()
	a.build_all_now()
	var ms: float = (Time.get_ticks_usec() - t0) / 1000.0
	print("[audio] total synthesis (sfx+ambience+movement+pads): %.1f ms" % ms)
	ok(a.ready_all, "ready_all")
	for b in AudioSys.BIOMES:
		var s: AudioStreamWAV = a.ambience_stream(b)
		eq(s.loop_mode, AudioStreamWAV.LOOP_FORWARD, "ambience %s loops" % b)
		gt(s.loop_end, 1000.0, "loop_end set")
		gt(_peak(s), 500.0, "ambience %s audible" % b)
		lt(_peak(s), 32767.0, "ambience %s unclipped" % b)
	var m: AudioStreamWAV = a.movement_stream()
	eq(m.loop_mode, AudioStreamWAV.LOOP_FORWARD, "movement loops")
	gt(_peak(m), 500.0, "movement audible")
	for midi in a._pad_pitches():
		var p: AudioStreamWAV = a.pad_stream(midi)
		gt(_peak(p), 500.0, "pad %d audible" % midi)
	a.free()


func test_api_headless() -> void:
	var a := _make()
	ok(AudioSys.instance == a, "instance set")
	AudioSys.sfx("eat")
	AudioSys.sfx_at("hit", Vector2(100, 0), Vector2.ZERO)
	AudioSys.sfx_at("hit", Vector2(5000, 0), Vector2.ZERO)
	a.play("eat_big", 0.8, 1.2)
	a.play("nonexistent")
	a.play_at("hurt", Vector2(10, 10), Vector2.ZERO, 900.0)
	a.set_movement(0.7)
	a.set_biome("vents")
	a.set_biome("bogus")
	a.set_intensity(0.9)
	a.start_ambience()
	a.start_music()
	a.haptic(20)
	a.set_volume("Music", 0.5)
	near(a.get_volume("Music"), 0.5, 0.001, "music volume")
	a.set_volume("SFX", 0.0)
	near(a.get_volume("SFX"), 0.0, 0.001, "sfx muted")
	a.set_volume("SFX", 1.0)
	for b in ["Music", "Ambience", "SFX"]:
		ok(AudioServer.get_bus_index(b) != -1, "bus %s" % b)
	for i in 5:
		await tree.process_frame
	a.stop_music()
	tree.root.remove_child(a)
	a.free()
	ok(AudioSys.instance == null, "instance cleared")
	AudioSys.sfx("eat")  # no-op without instance


func test_rate_limit() -> void:
	var a := _make()
	a.play("eat")
	var first: int = a._last_play["eat"]
	a.play("eat")
	eq(a._last_play["eat"], first, "retrigger suppressed")
	tree.root.remove_child(a)
	a.free()
