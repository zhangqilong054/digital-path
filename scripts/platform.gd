## 平台适配层：存储 / 音乐 / 音效 / 震动。
## 业务层只通过 NPPlatform.get_instance() 访问平台能力，不直接碰具体平台 API。
## 存档文件名避开 Windows 非法字符（':'），但逻辑 key 与 Cocos 版保持一致。

extends RefCounted

const SAVE_FILE := "user://number-path-progress-v1.json"
const MUTED_FILE := "user://number-path-sound-muted.txt"
const MUSIC_FILE := "user://number-path-music-on.txt"
const VIBRATION_FILE := "user://number-path-vibration-on.txt"
const MAX_GAIN := 0.08
const MAX_DURATION := 0.18
const RATE := 22050

const SOUND_TONES: Dictionary = {
	"place": [[440.0, 440.0, 0.0, 0.08, MAX_GAIN]],
	"link": [[660.0, 660.0, 0.0, 0.09, MAX_GAIN]],
	"key": [[880.0, 880.0, 0.0, 0.06, MAX_GAIN], [1320.0, 1320.0, 0.06, 0.07, MAX_GAIN]],
	"error": [[220.0, 140.0, 0.0, 0.14, MAX_GAIN]],
	"win": [[523.0, 523.0, 0.0, 0.05, MAX_GAIN], [659.0, 659.0, 0.05, 0.05, MAX_GAIN],
		[784.0, 784.0, 0.1, 0.05, MAX_GAIN]],
	"hint": [[1200.0, 1200.0, 0.0, 0.04, 0.05]],
}

static var _instance: RefCounted = null

var _player: AudioStreamPlayer = null
var _music_player: AudioStreamPlayer = null
var _streams: Dictionary = {}
var _muted_cache: Variant = null
var _music_cache: Variant = null
var _vibration_cache: Variant = null
var _music_stream: AudioStreamWAV = null


static func get_instance():
	if _instance == null:
		_instance = new()
	return _instance


func attach_player(player: AudioStreamPlayer) -> void:
	_player = player


func attach_music_player(player: AudioStreamPlayer) -> void:
	_music_player = player
	_apply_music()


func load_save(_key: String) -> String:
	if not FileAccess.file_exists(SAVE_FILE):
		return ""
	var f := FileAccess.open(SAVE_FILE, FileAccess.READ)
	if f == null:
		return ""
	var text: String = f.get_as_text()
	f.close()
	return text


func save_save(_key: String, value: String) -> void:
	var f := FileAccess.open(SAVE_FILE, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(value)
	f.close()


func is_muted() -> bool:
	if _muted_cache != null:
		return bool(_muted_cache)
	var v: bool = false
	if FileAccess.file_exists(MUTED_FILE):
		var f := FileAccess.open(MUTED_FILE, FileAccess.READ)
		if f != null:
			v = f.get_as_text().strip_edges() == "true"
			f.close()
	_muted_cache = v
	return v


func set_muted(value: bool) -> void:
	_muted_cache = value
	_write_bool(MUTED_FILE, value)


## ---------- 设置：音乐 / 音效 / 震动 ----------

static func _read_bool(path: String, default: bool) -> bool:
	if not FileAccess.file_exists(path):
		return default
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return default
	var v: bool = f.get_as_text().strip_edges() == "true"
	f.close()
	return v


static func _write_bool(path: String, value: bool) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.store_string("true" if value else "false")
	f.close()


func is_sound_on() -> bool:
	return not is_muted()


func set_sound_on(value: bool) -> void:
	set_muted(not value)


func is_music_on() -> bool:
	if _music_cache != null:
		return bool(_music_cache)
	_music_cache = _read_bool(MUSIC_FILE, true)
	return bool(_music_cache)


func set_music_on(value: bool) -> void:
	_music_cache = value
	_write_bool(MUSIC_FILE, value)
	_apply_music()


func is_vibration_on() -> bool:
	if _vibration_cache != null:
		return bool(_vibration_cache)
	_vibration_cache = _read_bool(VIBRATION_FILE, true)
	return bool(_vibration_cache)


func set_vibration_on(value: bool) -> void:
	_vibration_cache = value
	_write_bool(VIBRATION_FILE, value)


func _apply_music() -> void:
	if _music_player == null:
		return
	if not is_music_on():
		_music_player.stop()
		return
	if _music_stream == null:
		_music_stream = _make_music()
	if _music_player.stream != _music_stream:
		_music_player.stream = _music_stream
	if not _music_player.playing:
		_music_player.play()


func vibrate(kind: String) -> void:
	if not is_vibration_on() or not OS.has_feature("mobile"):
		return
	var ms: int = 30 if kind == "light" else (60 if kind == "medium" else 120)
	Input.vibrate_handheld(ms)


func play_sound(kind: String) -> void:
	if is_muted() or _player == null:
		return
	if not SOUND_TONES.has(kind):
		return
	if not _streams.has(kind):
		_streams[kind] = _make_stream(SOUND_TONES[kind])
	if _streams[kind] == null:
		return
	_player.stream = _streams[kind]
	_player.play()


## 7.4 秒循环背景音乐：C 大调分解和弦，尾部留静音避免循环爆音。
static func _make_music() -> AudioStreamWAV:
	var notes: Array = [
		[261.63, 0.0, 0.46], [329.63, 0.46, 0.46], [392.00, 0.92, 0.46], [523.25, 1.38, 0.46],
		[392.00, 1.84, 0.46], [329.63, 2.30, 0.46], [293.66, 2.76, 0.46], [349.23, 3.22, 0.46],
		[440.00, 3.68, 0.46], [587.33, 4.14, 0.46], [440.00, 4.60, 0.46], [349.23, 5.06, 0.46],
		[329.63, 5.52, 0.46], [392.00, 5.98, 0.46], [349.23, 6.44, 0.46], [0.0, 6.90, 0.50],
	]
	var count: int = int(7.4 * RATE)
	var pcm := PackedByteArray()
	pcm.resize(count * 2)
	for i in range(count):
		var t: float = float(i) / float(RATE)
		var mixed: float = 0.0
		for note in notes:
			var f: float = float(note[0])
			if f <= 0.0:
				continue
			var offset: float = float(note[1])
			var dur: float = float(note[2])
			var local: float = t - offset
			if local < 0.0 or local >= dur:
				continue
			var env: float = minf(1.0, local / 0.06) * minf(1.0, (dur - local) / 0.12)
			mixed += sin(TAU * f * local) * env * 0.045
		var sample: int = int(clampf(mixed, -1.0, 1.0) * 32767.0)
		pcm[i * 2] = sample & 0xFF
		pcm[i * 2 + 1] = (sample >> 8) & 0xFF
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.stereo = false
	wav.data = pcm
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_begin = 0
	wav.loop_end = count
	return wav


## 用 PCM 合成短音，和 Web 版 WebAudio 包络一致；不引入任何音频资源。
static func _make_stream(notes: Array) -> AudioStreamWAV:
	var count: int = int(MAX_DURATION * RATE)
	var pcm := PackedByteArray()
	pcm.resize(count * 2)
	for i in range(count):
		var t: float = float(i) / float(RATE)
		var mixed: float = 0.0
		for note in notes:
			var offset: float = float(note[2])
			var dur: float = float(note[3])
			var local: float = t - offset
			if local < 0.0 or local >= dur:
				continue
			var f: float = float(note[0]) + (float(note[1]) - float(note[0])) * (local / dur)
			var attack: float = minf(0.008, dur / 3.0)
			var env: float = minf(1.0, local / maxf(attack, 0.0001)) * (1.0 - local / dur)
			mixed += sin(TAU * f * local) * env * float(note[4])
		var sample: int = int(clampf(mixed, -1.0, 1.0) * 32767.0)
		pcm[i * 2] = sample & 0xFF
		pcm[i * 2 + 1] = (sample >> 8) & 0xFF
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.stereo = false
	wav.data = pcm
	return wav
