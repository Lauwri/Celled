class_name AudioSys
extends Node
## Fully procedural audio: SFX, movement texture, biome ambience and generative music.
## Everything is synthesised in GDScript into AudioStreamWAV (no external files, no autoloads).
## Long loops / pads are built lazily over several frames (see `ready_all`, `build_all_now()`).

const SFX_RATE: int = 22050
const LOOP_RATE: int = 11025  ## ambience / pads / movement are low-frequency content: half rate saves CPU
const POOL_SIZE: int = 12
const MIN_RETRIGGER_MS: int = 45
const BIOMES: Array = ["sunlit", "sediment", "vents", "depths"]
const SCALE: Array = [0, 3, 5, 7, 10]  ## minor pentatonic
const MUSIC_ROOT: int = 38  ## D2
const SOUND_NAMES: Array = [
	"eat", "eat_big", "gene", "divide", "mutate", "mutate_rare", "stage_up", "hit", "hurt", "cell_die", "die",
	"infect", "symptom", "recover", "heal", "ability_burst", "ability_jet", "ability_discharge",
	"ability_toxin_cloud", "ability_suction", "ability_camouflage", "ability_latch", "ability_shed",
	"ability_mend", "env_warn", "env_bad", "env_good", "boss_spawn", "boss_telegraph", "bond", "unbond",
	"objective", "achievement", "ui_click", "ui_back", "ui_error", "victory", "defeat", "respawn", "transition",
]
## Final peak level (0..1) for sounds that should sit quieter than the default.
const LEVELS: Dictionary = {
	"ui_click": 0.4, "ui_back": 0.4, "eat": 0.55, "symptom": 0.55, "env_warn": 0.6, "ability_camouflage": 0.5,
	"bond": 0.6, "unbond": 0.6, "gene": 0.6, "ability_latch": 0.7,
}

static var instance: AudioSys

var haptics_enabled: bool = true
var ready_all: bool = false

var _sfx: Dictionary = {}
var _ambience: Dictionary = {}
var _pads: Dictionary = {}
var _movement_stream: AudioStreamWAV
var _defs: Dictionary = {}
var _queue: Array = []
var _volumes: Dictionary = {"Music": 1.0, "Ambience": 1.0, "SFX": 1.0}
var _pool: Array[AudioStreamPlayer] = []
var _pool_next: int = 0
var _last_play: Dictionary = {}
var _synth_usec: int = 0

# movement
var _move_player: AudioStreamPlayer
var _move_target: float = 0.0
var _move_level: float = 0.0

# ambience
var _amb_players: Dictionary = {}
var _amb_weights: Dictionary = {}
var _biome: String = "sunlit"
var _amb_active: bool = false

# music
var _music_players: Array[AudioStreamPlayer] = []
var _music_on: bool = false
var _music_timer: float = 0.0
var _intensity: float = 0.0
var _intensity_target: float = 0.0
var _last_midi: int = -1


# ---- static convenience ------------------------------------------------------------------

static func sound_names() -> Array:
	return SOUND_NAMES.duplicate()


static func sfx(sound: String, volume: float = 1.0, pitch: float = 1.0) -> void:
	if instance != null:
		instance.play(sound, volume, pitch)


static func sfx_at(sound: String, world_pos: Vector2, listener: Vector2, max_dist: float = 900.0) -> void:
	if instance != null:
		instance.play_at(sound, world_pos, listener, max_dist)


# ---- lifecycle ---------------------------------------------------------------------------

func _enter_tree() -> void:
	instance = self


func _exit_tree() -> void:
	if instance == self:
		instance = null


func _ready() -> void:
	_ensure_buses()
	for i in POOL_SIZE:
		var p := AudioStreamPlayer.new()
		p.bus = "SFX"
		add_child(p)
		_pool.append(p)
	_move_player = AudioStreamPlayer.new()
	_move_player.bus = "SFX"
	_move_player.volume_db = -80.0
	add_child(_move_player)
	for b in BIOMES:
		var ap := AudioStreamPlayer.new()
		ap.bus = "Ambience"
		ap.volume_db = -80.0
		add_child(ap)
		_amb_players[b] = ap
		_amb_weights[b] = 1.0 if b == _biome else 0.0
	for i in 3:
		var mp := AudioStreamPlayer.new()
		mp.bus = "Music"
		add_child(mp)
		_music_players.append(mp)
	for b in BIOMES:
		_queue.append(["amb", b])
	_queue.append(["move", ""])
	for n in SOUND_NAMES:
		_queue.append(["sfx", n])
	for m in _pad_pitches():
		_queue.append(["pad", m])


func _process(delta: float) -> void:
	# lazy synthesis: one item per frame
	if not _queue.is_empty():
		_build_item(_queue.pop_front())
		if _queue.is_empty():
			ready_all = true
	_update_movement(delta)
	_update_ambience(delta)
	_update_music(delta)


## Forces every stream to be built synchronously.
func build_all_now() -> void:
	while not _queue.is_empty():
		_build_item(_queue.pop_front())
	for b in BIOMES:
		ambience_stream(b)
	movement_stream()
	for n in SOUND_NAMES:
		stream(n)
	for m in _pad_pitches():
		pad_stream(m)
	ready_all = true


## Microseconds spent in synthesis so far.
func synth_usec() -> int:
	return _synth_usec


func _build_item(item: Array) -> void:
	match item[0]:
		"amb": ambience_stream(item[1])
		"move": movement_stream()
		"sfx": stream(item[1])
		"pad": pad_stream(item[1])


# ---- buses / volume ----------------------------------------------------------------------

func _ensure_buses() -> void:
	for b in ["Music", "Ambience", "SFX"]:
		if AudioServer.get_bus_index(b) == -1:
			AudioServer.add_bus()
			var idx: int = AudioServer.bus_count - 1
			AudioServer.set_bus_name(idx, b)
			AudioServer.set_bus_send(idx, "Master")


func set_volume(bus: String, linear: float) -> void:
	linear = clampf(linear, 0.0, 1.0)
	_volumes[bus] = linear
	var idx: int = AudioServer.get_bus_index(bus)
	if idx == -1:
		return
	AudioServer.set_bus_mute(idx, linear <= 0.0)
	AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(linear, 0.0001)))


func get_volume(bus: String) -> float:
	return float(_volumes.get(bus, 1.0))


func haptic(ms: int) -> void:
	if haptics_enabled and OS.get_name() in ["Android", "iOS"]:
		Input.vibrate_handheld(ms)


# ---- SFX playback ------------------------------------------------------------------------

func play(sound: String, volume: float = 1.0, pitch: float = 1.0) -> void:
	if volume <= 0.001 or not SOUND_NAMES.has(sound) or _pool.is_empty():
		return
	var now: int = Time.get_ticks_msec()
	if now - int(_last_play.get(sound, -1000)) < MIN_RETRIGGER_MS:
		return
	_last_play[sound] = now
	var p: AudioStreamPlayer = null
	for i in POOL_SIZE:
		var c: AudioStreamPlayer = _pool[(_pool_next + i) % POOL_SIZE]
		if not c.playing:
			p = c
			_pool_next = (_pool_next + i + 1) % POOL_SIZE
			break
	if p == null:  # steal round-robin
		p = _pool[_pool_next]
		_pool_next = (_pool_next + 1) % POOL_SIZE
	p.stream = stream(sound)
	p.volume_db = linear_to_db(volume)
	p.pitch_scale = clampf(pitch * randf_range(0.96, 1.04), 0.25, 4.0)
	p.play()


func play_at(sound: String, world_pos: Vector2, listener: Vector2, max_dist: float = 900.0) -> void:
	var d: float = world_pos.distance_to(listener)
	if d >= max_dist or max_dist <= 0.0:
		return
	var k: float = 1.0 - d / max_dist
	play(sound, k * k)


# ---- movement ----------------------------------------------------------------------------

func set_movement(speed01: float) -> void:
	_move_target = clampf(speed01, 0.0, 1.0)


func _update_movement(delta: float) -> void:
	if _move_player == null:
		return
	_move_level = move_toward(_move_level, _move_target, delta * 2.0)
	if _move_level <= 0.01:
		if _move_player.playing and _move_target <= 0.0:
			_move_player.volume_db = -80.0
		return
	if not _move_player.playing:
		if _movement_stream == null:
			return
		_move_player.stream = _movement_stream
		_move_player.play()
	_move_player.volume_db = linear_to_db(_move_level * 0.5)
	_move_player.pitch_scale = 0.8 + 0.7 * _move_level


# ---- ambience ----------------------------------------------------------------------------

func start_ambience() -> void:
	_amb_active = true


func stop_ambience() -> void:
	_amb_active = false
	for b in BIOMES:
		(_amb_players[b] as AudioStreamPlayer).stop()


func set_biome(biome_id: String) -> void:
	if BIOMES.has(biome_id):
		_biome = biome_id


func _update_ambience(delta: float) -> void:
	if not _amb_active:
		return
	for b in BIOMES:
		var target: float = 1.0 if b == _biome else 0.0
		var w: float = move_toward(float(_amb_weights[b]), target, delta * 0.5)
		_amb_weights[b] = w
		var p: AudioStreamPlayer = _amb_players[b]
		if p.stream == null and _ambience.has(b):
			p.stream = _ambience[b]
		if p.stream != null and not p.playing and (w > 0.0 or target > 0.0):
			p.play()
		p.volume_db = linear_to_db(maxf(w * 0.8, 0.0001))


# ---- music -------------------------------------------------------------------------------

func start_music() -> void:
	_music_on = true
	_music_timer = 0.5


func stop_music() -> void:
	_music_on = false


func set_intensity(x: float) -> void:
	_intensity_target = clampf(x, 0.0, 1.0)


func _update_music(delta: float) -> void:
	_intensity = move_toward(_intensity, _intensity_target, delta * 0.25)
	if not _music_on:
		return
	_music_timer -= delta
	if _music_timer > 0.0:
		return
	var midi: int = _pick_note()
	var voice: AudioStreamPlayer = null
	for mp in _music_players:
		if not mp.playing:
			voice = mp
			break
	if voice != null:
		voice.stream = pad_stream(midi)
		voice.volume_db = randf_range(-9.0, -5.0) - 4.0 * _intensity
		voice.pitch_scale = 1.0
		voice.play()
		_last_midi = midi
	_music_timer = lerpf(4.5, 1.6, _intensity) * randf_range(0.7, 1.3)


func _pad_pitches() -> Array:
	var out: Array = []
	for oct in [12, 24]:
		for s in SCALE:
			out.append(MUSIC_ROOT + oct + s)
	out.append(MUSIC_ROOT + 12 + 1)  # tension tones (minor 2nd / tritone against the root)
	out.append(MUSIC_ROOT + 12 + 6)
	return out


func _pick_note() -> int:
	var low_p: float = 0.3 + 0.6 * _intensity
	var base: int = MUSIC_ROOT + (12 if randf() < low_p else 24)
	var midi: int = base + int(SCALE[randi() % SCALE.size()])
	if randf() < _intensity * 0.6:
		midi = MUSIC_ROOT + 12 + (1 if randf() < 0.5 else 6)
	elif _last_midi > 0 and randf() < 0.4:
		# prefer a stepwise / consonant neighbour of the previous note
		midi = _last_midi + [-5, -3, 3, 5, 7][randi() % 5]
		if not _pad_pitches().has(midi):
			midi = base + int(SCALE[randi() % SCALE.size()])
	# prefer already-built pitches so the scheduler never stalls on synthesis
	if not _pads.has(midi) and not _pads.is_empty():
		var built: Array = _pads.keys()
		midi = built[randi() % built.size()]
	return midi


# ---- stream access (lazy, cached) --------------------------------------------------------

func stream(sound: String) -> AudioStreamWAV:
	if _sfx.has(sound):
		return _sfx[sound]
	var t0: int = Time.get_ticks_usec()
	var def: Array = _sound_def(sound)
	var buf: PackedFloat32Array = _render(def, SFX_RATE)
	var s: AudioStreamWAV = _to_wav(buf, SFX_RATE, float(LEVELS.get(sound, 0.8)), false)
	_sfx[sound] = s
	_synth_usec += Time.get_ticks_usec() - t0
	return s


func movement_stream() -> AudioStreamWAV:
	if _movement_stream != null:
		return _movement_stream
	var t0: int = Time.get_ticks_usec()
	var n: int = int(1.6 * LOOP_RATE)
	var x: int = int(0.3 * LOOP_RATE)
	var buf := PackedFloat32Array()
	buf.resize(n + x)
	var inv: float = 1.0 / LOOP_RATE
	var a1: float = minf(1.0, TAU * 900.0 * inv)
	var a2: float = minf(1.0, TAU * 180.0 * inv)
	var l1: float = 0.0
	var l2: float = 0.0
	for i in n + x:
		var w: float = randf() * 2.0 - 1.0
		l1 += a1 * (w - l1)
		l2 += a2 * (w - l2)
		var swell: float = 0.65 + 0.35 * sin(TAU * 1.25 * i * inv)
		buf[i] = (l1 - l2) * swell
	_movement_stream = _to_wav(_crossfade_loop(buf, n, x), LOOP_RATE, 0.7, true)
	_synth_usec += Time.get_ticks_usec() - t0
	return _movement_stream


func ambience_stream(biome: String) -> AudioStreamWAV:
	if _ambience.has(biome):
		return _ambience[biome]
	var t0: int = Time.get_ticks_usec()
	# [rumble cutoff, rumble gain, hiss cutoff, hiss gain, drone hz a, drone hz b, drone gain, bubbles/s, bub lo, bub hi, bub amp]
	var P: Array
	match biome:
		"sunlit": P = [320.0, 0.35, 2600.0, 0.10, 220.0, 331.0, 0.04, 2.5, 600.0, 1500.0, 0.35]
		"sediment": P = [140.0, 0.55, 500.0, 0.03, 110.0, 164.0, 0.05, 0.8, 300.0, 600.0, 0.25]
		"vents": P = [90.0, 0.95, 700.0, 0.14, 55.0, 82.5, 0.20, 2.0, 200.0, 500.0, 0.45]
		_: P = [60.0, 0.30, 200.0, 0.02, 38.0, 41.0, 0.50, 0.3, 150.0, 300.0, 0.25]
	var n: int = int(4.0 * LOOP_RATE)
	var x: int = int(0.5 * LOOP_RATE)
	var total: int = n + x
	var buf := PackedFloat32Array()
	buf.resize(total)
	var inv: float = 1.0 / LOOP_RATE
	var a1: float = minf(1.0, TAU * float(P[0]) * inv)
	var a2: float = minf(1.0, TAU * float(P[2]) * inv)
	var g1: float = float(P[1]) * clampf(0.5 / sqrt(a1), 1.0, 8.0)
	var g2: float = float(P[3]) * clampf(0.5 / sqrt(a2), 1.0, 8.0)
	var l1: float = 0.0
	var l1b: float = 0.0
	var l2: float = 0.0
	var wa: float = TAU * float(P[4]) * inv
	var wb: float = TAU * float(P[5]) * inv
	var dg: float = float(P[6])
	for i in total:
		var w: float = randf() * 2.0 - 1.0
		l1 += a1 * (w - l1)
		l1b += a1 * (l1 - l1b)
		l2 += a2 * (w - l2)
		var slow: float = 0.75 + 0.25 * sin(TAU * 0.35 * i * inv)
		buf[i] = (l1b * g1 + l2 * g2) * slow + dg * (sin(wa * i) + sin(wb * i))
	# occasional bubbles
	var count: int = int(float(P[7]) * 4.0)
	for b in count:
		var f0: float = randf_range(float(P[8]), float(P[9]))
		_layer(buf, LOOP_RATE, "s", randf() * (total * inv - 0.2), 0.12, f0, f0 * 1.8, float(P[10]) * randf_range(0.5, 1.0), 30.0, 0.003)
	_ambience[biome] = _to_wav(_crossfade_loop(buf, n, x), LOOP_RATE, 0.6, true)
	_synth_usec += Time.get_ticks_usec() - t0
	return _ambience[biome]


func pad_stream(midi: int) -> AudioStreamWAV:
	if _pads.has(midi):
		return _pads[midi]
	var t0: int = Time.get_ticks_usec()
	var f: float = 440.0 * pow(2.0, (midi - 69) / 12.0)
	var n: int = int(3.6 * LOOP_RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var inv: float = 1.0 / LOOP_RATE
	var w: float = TAU * f * inv
	var w2: float = w * 1.004
	var w3: float = w * 2.0
	var tri: float = 0.0
	for i in n:
		var u: float = float(i) / n
		var e: float = sin(PI * pow(u, 0.7))  # slow attack, long release
		e *= e
		tri = sin(w * i) + sin(w2 * i) + 0.3 * sin(w3 * i)
		buf[i] = tri * e
	_pads[midi] = _to_wav(buf, LOOP_RATE, 0.5, false)
	_synth_usec += Time.get_ticks_usec() - t0
	return _pads[midi]


# ---- synthesis core ----------------------------------------------------------------------

## Layer = [kind, start, dur, f0, f1, amp, decay_per_sec, attack]; kind "s" sine, "t" soft tone, "n" low-passed noise.
func _tone(start: float, dur: float, f0: float, f1: float, amp: float = 1.0, decay: float = 6.0, att: float = 0.01, kind: String = "t") -> Array:
	return [kind, start, dur, f0, f1, amp, decay, att]


func _noise(start: float, dur: float, f0: float, f1: float, amp: float = 1.0, decay: float = 8.0, att: float = 0.003) -> Array:
	return ["n", start, dur, f0, f1, amp, decay, att]


func _arp(freqs: Array, step: float, dur: float, amp: float = 1.0, decay: float = 7.0, att: float = 0.01) -> Array:
	var out: Array = []
	for i in freqs.size():
		out.append(_tone(step * i, dur, float(freqs[i]), float(freqs[i]), amp, decay, att))
	return out


func _sound_def(sound: String) -> Array:
	var d: Array = []
	match sound:
		"eat":
			d = [_tone(0, 0.12, 400, 900, 1.0, 25, 0.002, "s"), _noise(0, 0.05, 3000, 1500, 0.3, 60)]
		"eat_big":
			d = [_tone(0, 0.22, 250, 700, 1.0, 12, 0.003, "s"), _tone(0.05, 0.18, 500, 1100, 0.6, 15, 0.003, "s"),
				_noise(0, 0.08, 2500, 800, 0.3, 40)]
		"gene":
			d = _arp([659, 880, 1175], 0.07, 0.18, 1.0, 14)
		"divide":
			d = [_tone(0, 0.4, 300, 620, 1.0, 5, 0.02, "s"), _tone(0, 0.4, 300, 190, 0.8, 5, 0.02, "s"),
				_noise(0, 0.3, 900, 300, 0.25, 8, 0.05)]
		"mutate":
			d = [_tone(0, 0.5, 400, 800, 0.7, 5, 0.03, "s"), _tone(0, 0.5, 410, 1210, 0.5, 5, 0.03, "s"),
				_noise(0, 0.4, 1200, 400, 0.2, 6, 0.05)]
		"mutate_rare":
			d = _arp([784, 988, 1175, 1568], 0.06, 0.6, 1.0, 5, 0.01)
			d.append(_tone(0, 0.7, 392, 392, 0.5, 4, 0.05, "s"))
		"stage_up":
			d = _arp([523, 659, 784, 1047], 0.1, 0.4, 1.0, 6, 0.01)
		"hit":
			d = [_noise(0, 0.12, 1500, 300, 1.0, 30), _tone(0, 0.1, 160, 80, 0.9, 30, 0.002, "s")]
		"hurt":
			d = [_tone(0, 0.3, 300, 120, 1.0, 8, 0.005), _noise(0, 0.15, 800, 200, 0.5, 20)]
		"cell_die":
			d = [_tone(0, 0.25, 500, 150, 1.0, 10, 0.003, "s"), _noise(0, 0.1, 2000, 500, 0.5, 30),
				_tone(0.08, 0.12, 700, 1100, 0.4, 25, 0.002, "s")]
		"die":
			d = [_tone(0, 0.9, 330, 60, 1.0, 3, 0.01), _noise(0, 0.7, 1200, 150, 0.4, 4, 0.01)]
		"infect":
			d = [_tone(0, 0.5, 220, 180, 0.8, 4, 0.1, "s"), _tone(0, 0.5, 227, 190, 0.8, 4, 0.1, "s"),
				_noise(0, 0.4, 500, 1400, 0.3, 5, 0.1)]
		"symptom":
			d = [_tone(0, 0.2, 300, 250, 1.0, 10, 0.01), _tone(0.12, 0.2, 280, 220, 0.8, 10, 0.01)]
		"recover":
			d = [_tone(0, 0.3, 440, 660, 0.8, 6, 0.03, "s"), _tone(0.1, 0.35, 660, 880, 0.8, 6, 0.03, "s")]
		"heal":
			d = _arp([523, 659, 784], 0.08, 0.5, 1.0, 6, 0.02)
		"ability_burst":
			d = [_noise(0, 0.3, 4000, 300, 1.0, 9), _tone(0, 0.3, 200, 60, 0.9, 10, 0.003, "s")]
		"ability_jet":
			d = [_noise(0, 0.5, 600, 2500, 1.0, 3, 0.05), _tone(0, 0.5, 120, 90, 0.5, 4, 0.05, "s")]
		"ability_discharge":
			d = [_tone(0, 0.25, 1800, 200, 0.8, 12, 0.002, "s"), _noise(0, 0.04, 5000, 3000, 0.6, 25),
				_noise(0.05, 0.04, 5000, 3000, 0.5, 25), _noise(0.11, 0.04, 5000, 3000, 0.4, 25),
				_noise(0.17, 0.05, 4000, 2000, 0.3, 25)]
		"ability_toxin_cloud":
			d = [_noise(0, 0.7, 600, 300, 1.0, 4, 0.15), _tone(0, 0.7, 140, 110, 0.4, 4, 0.1, "s"),
				_tone(0.2, 0.1, 300, 600, 0.3, 30, 0.003, "s"), _tone(0.4, 0.1, 250, 500, 0.3, 30, 0.003, "s")]
		"ability_suction":
			d = [_noise(0, 0.45, 300, 2000, 1.0, 3, 0.01), _tone(0, 0.45, 200, 600, 0.4, 5, 0.01, "s")]
		"ability_camouflage":
			d = [_tone(0, 0.6, 1175, 587, 0.8, 4, 0.15, "s"), _tone(0, 0.6, 1190, 595, 0.8, 4, 0.15, "s")]
		"ability_latch":
			d = [_tone(0, 0.08, 220, 200, 1.0, 40, 0.002, "s"), _tone(0.06, 0.1, 440, 330, 0.7, 25, 0.002, "s"),
				_noise(0, 0.02, 3000, 2000, 0.4, 100)]
		"ability_shed":
			d = [_noise(0, 0.25, 3000, 800, 1.0, 12), _tone(0, 0.2, 600, 300, 0.5, 12, 0.003)]
		"ability_mend":
			d = _arp([392, 494, 587], 0.09, 0.4, 1.0, 7, 0.02)
		"env_warn":
			d = [_tone(0, 0.3, 220, 220, 1.0, 8, 0.03), _tone(0.22, 0.3, 196, 196, 0.9, 8, 0.03)]
		"env_bad":
			d = [_tone(0, 0.6, 180, 90, 1.0, 4, 0.02, "s"), _noise(0, 0.5, 400, 150, 0.5, 4, 0.05)]
		"env_good":
			d = _arp([523, 784], 0.1, 0.5, 1.0, 6, 0.02)
		"boss_spawn":
			d = [_tone(0, 1.2, 70, 55, 1.0, 1.5, 0.2, "s"), _tone(0, 1.2, 105, 82, 0.6, 1.5, 0.2, "s"),
				_noise(0, 1.0, 300, 100, 0.4, 2, 0.3), _tone(0.4, 0.8, 140, 110, 0.4, 3, 0.1)]
		"boss_telegraph":
			d = [_tone(0, 0.8, 110, 220, 0.8, 0.5, 0.3, "s"), _tone(0, 0.8, 112, 224, 0.6, 0.5, 0.3, "s"),
				_tone(0.3, 0.2, 330, 330, 0.3, 12, 0.01), _tone(0.55, 0.2, 330, 330, 0.3, 12, 0.01)]
		"bond":
			d = _arp([392, 587], 0.07, 0.35, 1.0, 9, 0.01)
		"unbond":
			d = _arp([587, 392], 0.07, 0.35, 1.0, 9, 0.01)
		"objective":
			d = _arp([523, 659], 0.12, 0.3, 1.0, 8, 0.01)
		"achievement":
			d = _arp([784, 988, 1175, 1568], 0.1, 0.5, 1.0, 5, 0.01)
			d.append(_tone(0.35, 0.6, 1580, 1580, 0.3, 5, 0.01, "s"))
		"ui_click":
			d = [_tone(0, 0.05, 900, 700, 1.0, 60, 0.002, "s"), _noise(0, 0.02, 3000, 2000, 0.2, 100)]
		"ui_back":
			d = [_tone(0, 0.07, 600, 400, 1.0, 50, 0.002, "s")]
		"ui_error":
			d = [_tone(0, 0.16, 200, 200, 1.0, 15, 0.01), _tone(0.12, 0.16, 170, 170, 1.0, 15, 0.01)]
		"victory":
			d = _arp([523, 659, 784, 1047], 0.12, 0.4, 0.8, 6, 0.01)
			for f in [523, 659, 784]:
				d.append(_tone(0.5, 0.9, float(f), float(f), 0.6, 3, 0.02))
		"defeat":
			d = _arp([392, 330, 262], 0.3, 0.5, 1.0, 5, 0.02)
		"respawn":
			d = [_tone(0, 0.5, 200, 800, 0.8, 4, 0.05, "s"), _tone(0.3, 0.4, 880, 880, 0.5, 8, 0.01)]
		"transition":
			d = [_noise(0, 0.8, 500, 1500, 1.0, 3, 0.4), _tone(0, 0.8, 200, 500, 0.4, 3, 0.3, "s")]
		_:
			d = [_tone(0, 0.1, 440, 440, 1.0, 20)]
	return d


func _render(layers: Array, rate: int) -> PackedFloat32Array:
	var end: float = 0.0
	for l in layers:
		end = maxf(end, float(l[1]) + float(l[2]))
	var buf := PackedFloat32Array()
	buf.resize(int((end + 0.02) * rate) + 1)
	for l in layers:
		_layer(buf, rate, l[0], l[1], l[2], l[3], l[4], l[5], l[6], l[7])
	return buf


func _layer(buf: PackedFloat32Array, rate: int, kind: String, start: float, dur: float, f0: float, f1: float,
		amp: float, decay: float, attack: float) -> void:
	var i0: int = int(start * rate)
	var n: int = mini(int(dur * rate), buf.size() - i0)
	if n <= 0:
		return
	var inv: float = 1.0 / rate
	var em: float = exp(-decay * inv)
	var env: float = amp
	var fade: int = maxi(1, int(0.005 * rate))
	if kind == "n":
		var a_avg: float = minf(1.0, TAU * (f0 + f1) * 0.5 * inv)
		var gain: float = amp * clampf(0.6 / sqrt(a_avg), 1.0, 8.0)
		env = gain
		var l1: float = 0.0
		var l2: float = 0.0
		for k in n:
			var f: float = f0 + (f1 - f0) * float(k) / n
			var a: float = minf(1.0, TAU * f * inv)
			var x: float = randf() * 2.0 - 1.0
			l1 += a * (x - l1)
			l2 += a * (l1 - l2)
			var e: float = env
			env *= em
			var t: float = k * inv
			if t < attack:
				e *= t / attack
			if n - k < fade:
				e *= float(n - k) / fade
			buf[i0 + k] += l2 * e
	else:
		var phase: float = 0.0
		var soft: bool = kind == "t"
		for k in n:
			var f: float = f0 + (f1 - f0) * float(k) / n
			phase += f * inv
			var p: float = phase * TAU
			var v: float = sin(p)
			if soft:
				v = 0.8 * v + 0.2 * sin(2.0 * p) + 0.06 * sin(3.0 * p)
			var e: float = env
			env *= em
			var t: float = k * inv
			if t < attack:
				e *= t / attack
			if n - k < fade:
				e *= float(n - k) / fade
			buf[i0 + k] += v * e


## Builds a seamless loop of n samples from n + x rendered samples (tail crossfaded into head).
func _crossfade_loop(buf: PackedFloat32Array, n: int, x: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		out[i] = buf[i]
	for i in x:
		var w: float = float(i) / x
		out[i] = buf[i] * w + buf[n + i] * (1.0 - w)
	return out


func _to_wav(buf: PackedFloat32Array, rate: int, level: float, loop: bool) -> AudioStreamWAV:
	var n: int = buf.size()
	var peak: float = 0.0001
	for i in n:
		var a: float = absf(buf[i])
		if a > peak:
			peak = a
	var g: float = level * 32767.0 / peak
	var bytes := PackedByteArray()
	bytes.resize(n * 2)
	for i in n:
		bytes.encode_s16(i * 2, int(buf[i] * g))
	var s := AudioStreamWAV.new()
	s.format = AudioStreamWAV.FORMAT_16_BITS
	s.mix_rate = rate
	s.stereo = false
	s.data = bytes
	if loop:
		s.loop_mode = AudioStreamWAV.LOOP_FORWARD
		s.loop_begin = 0
		s.loop_end = n
	return s
