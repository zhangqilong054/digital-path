## 音频管理：背景音乐资源播放 / 操作音效合成 / Music·SFX 双总线 / 线性音量换算成 dB。
##
## 职责边界：
##   · 本类只负责「怎么播」——播放器、总线、音量、淡入淡出、生命周期。
##   · 「存哪里」仍归 `platform.gd`（用户设置持久化 + 震动），由 game_controller
##     在启动与设置变更时调用 `apply_settings()` 把开关与音量推入这里。
##   · 背景音乐是导入的 OGG 资源（`assets/audio/music/bgm_main.ogg`，导入时已开 loop），
##     不再运行时合成；音效仍是 PCM 合成，保持与 Web 版一致的包络。
##
## 总线关系：MusicPlayer → Music 总线 → Master；SfxPlayer → SFX 总线 → Master。
## 音量滑块作用在总线上，播放器自身的 volume_db 只用来做淡入淡出，两者互不干扰。

extends Node

const BGM_PATH := "res://assets/audio/music/bgm_main.ogg"

const BUS_MUSIC := "Music"
const BUS_SFX := "SFX"

## 曲目已归一化到 -16 LUFS / TP -2.2 dBTP（见 tools/tests/verify_audio.gd），
## 音乐总线固定再留 4 dB 余量；音效沿用旧版「直连 Master」的增益。
## 默认值 0.65 / 0.8 下两者相差约 5.8 dB，与改造前的 -6 dB 音乐偏移基本等价。
const MUSIC_BASE_DB := -4.0
const SFX_BASE_DB := 0.0

const SILENT_DB := -40.0
const MUTE_DB := -80.0
const FADE_IN_SEC := 0.8
const FADE_OUT_SEC := 0.5

## 结算降音量（ducking）：弹窗出现时把播放器压低，突出胜利/失败音效；
## 弹窗关闭后恢复。作用在播放器 volume_db，不碰总线，所以不影响滑块读数。
const DUCK_DB := -8.0
const DUCK_IN_SEC := 0.25
const DUCK_OUT_SEC := 0.4

const MAX_GAIN := 0.08
const MAX_DURATION := 0.18
const RATE := 22050

const DEFAULT_MUSIC_VOLUME := 0.65
const DEFAULT_SFX_VOLUME := 0.8

## 六种操作音：每个音符 = [起始频率, 结束频率, 起始秒, 时长秒, 振幅]
const SOUND_TONES: Dictionary = {
	"place": [[440.0, 440.0, 0.0, 0.08, MAX_GAIN]],
	"link": [[660.0, 660.0, 0.0, 0.09, MAX_GAIN]],
	"key": [[880.0, 880.0, 0.0, 0.06, MAX_GAIN], [1320.0, 1320.0, 0.06, 0.07, MAX_GAIN]],
	"error": [[220.0, 140.0, 0.0, 0.14, MAX_GAIN]],
	"win": [[523.0, 523.0, 0.0, 0.05, MAX_GAIN], [659.0, 659.0, 0.05, 0.05, MAX_GAIN],
		[784.0, 784.0, 0.1, 0.05, MAX_GAIN]],
	"hint": [[1200.0, 1200.0, 0.0, 0.04, 0.05]],
}

var music_enabled: bool = true
var sfx_enabled: bool = true
var music_volume: float = DEFAULT_MUSIC_VOLUME
var sfx_volume: float = DEFAULT_SFX_VOLUME
var music_ducked: bool = false

var _music: AudioStreamPlayer = null
var _sfx: AudioStreamPlayer = null
var _bgm: AudioStream = null
var _streams: Dictionary = {}
var _fade: Tween = null


func _ready() -> void:
	_music = AudioStreamPlayer.new()
	_music.name = "MusicPlayer"
	_music.bus = BUS_MUSIC
	_music.volume_db = SILENT_DB
	add_child(_music)
	_sfx = AudioStreamPlayer.new()
	_sfx.name = "SfxPlayer"
	_sfx.bus = BUS_SFX
	add_child(_sfx)
	_apply_bus_volume()


# ---------- 音量换算 ----------

## 线性 0–1 → dB。0 直接落到 MUTE_DB，避免 log(0) 与 -inf。
static func volume_to_db(value: float, base_db: float = 0.0) -> float:
	var v: float = clampf(value, 0.0, 1.0)
	if v <= 0.0001:
		return MUTE_DB
	return base_db + linear_to_db(v)


static func music_db(value: float) -> float:
	return volume_to_db(value, MUSIC_BASE_DB)


static func sfx_db(value: float) -> float:
	return volume_to_db(value, SFX_BASE_DB)


func _apply_bus_volume() -> void:
	_set_bus_db(BUS_MUSIC, music_db(music_volume))
	_set_bus_db(BUS_SFX, sfx_db(sfx_volume))


static func _set_bus_db(bus: String, db: float) -> void:
	# 总线布局缺失时（例如单独跑脚本未加载 default_bus_layout.tres）静默跳过，
	# 不抛错——界面与设置仍然可用，只是没有音量分级。
	var idx: int = AudioServer.get_bus_index(bus)
	if idx >= 0:
		AudioServer.set_bus_volume_db(idx, db)


# ---------- 设置入口（由控制器推入） ----------

func apply_settings(music_on: bool, sfx_on: bool, music_vol: float, sfx_vol: float) -> void:
	sfx_enabled = sfx_on
	music_enabled = music_on
	music_volume = clampf(music_vol, 0.0, 1.0)
	sfx_volume = clampf(sfx_vol, 0.0, 1.0)
	_apply_bus_volume()
	if music_enabled:
		play_music()
	else:
		stop_music(false)


func set_music_enabled(value: bool) -> void:
	music_enabled = value
	if value:
		play_music()
	else:
		stop_music()


func set_sfx_enabled(value: bool) -> void:
	sfx_enabled = value


func set_music_volume(value: float) -> void:
	music_volume = clampf(value, 0.0, 1.0)
	_set_bus_db(BUS_MUSIC, music_db(music_volume))


func set_sfx_volume(value: float) -> void:
	sfx_volume = clampf(value, 0.0, 1.0)
	_set_bus_db(BUS_SFX, sfx_db(sfx_volume))


## 结算 / 失败 / 重开确认弹窗期间临时降低音乐音量。
## 幂等：同一状态重复调用不会重新起 tween；未播放时只记状态，等下次 play_music 生效。
func set_music_ducked(active: bool) -> void:
	if music_ducked == active:
		return
	music_ducked = active
	if _music == null or not _music.playing:
		return
	_fade_to(_rest_db(), DUCK_IN_SEC if active else DUCK_OUT_SEC)


## 正常播放时播放器应有的 dB（0 dB 或 duck 后的 -8 dB）；淡入淡出都朝这个目标走。
func _rest_db() -> float:
	return DUCK_DB if music_ducked else 0.0


# ---------- 播放 ----------

## 幂等：已在播放时不做任何事，因此切关 / 重开 / 回标题页都不会重启音乐。
func play_music(fade: bool = true) -> void:
	if not music_enabled or _music == null:
		return
	if _music.stream == null:
		_bgm = load(BGM_PATH)
		if _bgm == null:
			return
		_music.stream = _bgm
	if _music.playing:
		return
	# 淡入起点取静音；duck 中重启也朝 _rest_db() 收，而不是固定 0 dB
	_music.volume_db = SILENT_DB if fade else _rest_db()
	_music.play()
	if fade:
		_fade_to(_rest_db(), FADE_IN_SEC)


func stop_music(fade: bool = true) -> void:
	if _music == null:
		return
	if not fade or not _music.playing:
		_kill_fade()
		_music.stop()
		_music.volume_db = SILENT_DB
		return
	_fade_to(SILENT_DB, FADE_OUT_SEC)
	if _fade != null:
		_fade.tween_callback(_music.stop)


func is_music_playing() -> bool:
	return _music != null and _music.playing


func play_sfx(kind: String) -> void:
	if not sfx_enabled or _sfx == null:
		return
	if not SOUND_TONES.has(kind):
		return
	if not _streams.has(kind):
		_streams[kind] = _make_stream(SOUND_TONES[kind])
	if _streams[kind] == null:
		return
	_sfx.stream = _streams[kind]
	_sfx.play()


## 退出场景时切断播放器引用，避免音频服务端持有 playback 到进程结束
func shutdown() -> void:
	_kill_fade()
	music_ducked = false
	if _music != null:
		_music.stop()
		_music.stream = null
	if _sfx != null:
		_sfx.stop()
		_sfx.stream = null
	_bgm = null
	_streams.clear()


func _fade_to(target_db: float, dur: float) -> void:
	_kill_fade()
	if _music == null:
		return
	_fade = create_tween()
	_fade.tween_property(_music, "volume_db", target_db, dur)


func _kill_fade() -> void:
	if _fade != null and _fade.is_valid():
		_fade.kill()
	_fade = null


func _make_stream(notes: Array) -> AudioStreamWAV:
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
