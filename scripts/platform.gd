## 平台适配层：用户设置的持久化 + 震动。音频播放本身在 scripts/audio/audio_manager.gd。
##
## 边界：本文件只回答「用户选了什么」，不碰 AudioStreamPlayer / 音频总线。
## 业务层只通过 Platform.get_instance() 读写设置；设置变化后由 game_controller
## 调用 AudioManager.apply_settings() 推入播放层，两层之间没有反向依赖。
##
## 设置一律沿用旧版的单文件纯文本（`user://*.txt`），不改成 JSON：
## 老玩家的三份开关文件原样可读，新增的两份音量文件缺失时回落到默认值，
## 因此不存在「迁移一次、失败就丢设置」的风险。

extends RefCounted

const MUTED_FILE := "user://number-path-sound-muted.txt"
const MUSIC_FILE := "user://number-path-music-on.txt"
const VIBRATION_FILE := "user://number-path-vibration-on.txt"
const MUSIC_VOLUME_FILE := "user://number-path-music-volume.txt"
const SFX_VOLUME_FILE := "user://number-path-sfx-volume.txt"
const TUTORIAL_FILE := "user://number-path-tutorial-seen.txt"

const DEFAULT_MUSIC_VOLUME := 0.65
const DEFAULT_SFX_VOLUME := 0.8

static var _instance: RefCounted = null

var _muted_cache: Variant = null
var _music_cache: Variant = null
var _vibration_cache: Variant = null
var _music_volume_cache: Variant = null
var _sfx_volume_cache: Variant = null
var _tutorial_cache: Variant = null


static func get_instance():
	if _instance == null:
		_instance = new()
	return _instance


# ---------- 音乐 / 音效 / 震动 开关 ----------

func is_muted() -> bool:
	if _muted_cache != null:
		return bool(_muted_cache)
	_muted_cache = _read_bool(MUTED_FILE, false)
	return bool(_muted_cache)


func set_muted(value: bool) -> void:
	_muted_cache = value
	_write_bool(MUTED_FILE, value)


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


func is_vibration_on() -> bool:
	if _vibration_cache != null:
		return bool(_vibration_cache)
	_vibration_cache = _read_bool(VIBRATION_FILE, true)
	return bool(_vibration_cache)


func set_vibration_on(value: bool) -> void:
	_vibration_cache = value
	_write_bool(VIBRATION_FILE, value)


# ---------- 首次引导 ----------

## 引导只出现一次：看过（或主动跳过）就落一个文件，之后不再打扰。
## 与其它开关一样用纯文本单文件，缺失即「没看过」，老玩家升级后正好看一次。
func is_tutorial_seen() -> bool:
	if _tutorial_cache != null:
		return bool(_tutorial_cache)
	_tutorial_cache = _read_bool(TUTORIAL_FILE, false)
	return bool(_tutorial_cache)


func set_tutorial_seen(value: bool) -> void:
	_tutorial_cache = value
	_write_bool(TUTORIAL_FILE, value)


# ---------- 音量（线性 0–1，转 dB 由 AudioManager 负责） ----------

func is_music_volume() -> float:
	if _music_volume_cache != null:
		return float(_music_volume_cache)
	_music_volume_cache = _read_float(MUSIC_VOLUME_FILE, DEFAULT_MUSIC_VOLUME)
	return float(_music_volume_cache)


func set_music_volume(value: float) -> void:
	var v: float = clampf(value, 0.0, 1.0)
	_music_volume_cache = v
	_write_float(MUSIC_VOLUME_FILE, v)


func is_sfx_volume() -> float:
	if _sfx_volume_cache != null:
		return float(_sfx_volume_cache)
	_sfx_volume_cache = _read_float(SFX_VOLUME_FILE, DEFAULT_SFX_VOLUME)
	return float(_sfx_volume_cache)


func set_sfx_volume(value: float) -> void:
	var v: float = clampf(value, 0.0, 1.0)
	_sfx_volume_cache = v
	_write_float(SFX_VOLUME_FILE, v)


# ---------- 震动 ----------

func vibrate(kind: String) -> void:
	if not is_vibration_on() or not OS.has_feature("mobile"):
		return
	var ms: int = 30 if kind == "light" else (60 if kind == "medium" else 120)
	Input.vibrate_handheld(ms)


# ---------- 读写 ----------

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


## 非法内容（空文件 / 非数字 / 超范围）一律回落到默认值并夹取到 0–1，
## 与存档解析的容错方向一致：坏数据不能把音量变成 0 或 1 以外的值。
static func _read_float(path: String, default: float) -> float:
	if not FileAccess.file_exists(path):
		return default
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return default
	var text: String = f.get_as_text().strip_edges()
	f.close()
	if not text.is_valid_float():
		return default
	return clampf(text.to_float(), 0.0, 1.0)


static func _write_float(path: String, value: float) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.store_string("%.4f" % clampf(value, 0.0, 1.0))
	f.close()
