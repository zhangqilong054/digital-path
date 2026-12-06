extends SceneTree
## 音频资源与总线静态校验（headless）：
##   Godot.console.exe --headless --path . --script res://tools/tests/verify_audio.gd
## 只校验「资源和总线本身」是否符合 BGM 规范：
##   · OGG 导出参数（时长 / 循环点）
##   · default_bus_layout.tres 里的 Music / SFX 双总线
##   · 线性音量 → dB 的换算（0 必须落到静音而不是 -inf）
## 播放器行为与设置链路在 verify_core.gd 里由主场景实例驱动。

const BGM_PATH := "res://assets/audio/music/bgm_main.ogg"
const AudioManager = preload("res://scripts/audio/audio_manager.gd")
const EXPECT_LENGTH := 170.5
const LENGTH_TOL := 0.5

var _pass := 0
var _fail := 0


func _init() -> void:
	print("=== verify_audio ===")
	_check_exists()
	_check_stream()
	_check_buses()
	_check_volume_curve()
	_check_duck()
	print("--- %d 断言通过 / %d 失败 ---" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _ok(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		printerr("FAIL: " + msg)


func _check_exists() -> void:
	_ok(ResourceLoader.exists(BGM_PATH), "BGM 资源存在: " + BGM_PATH)


func _check_stream() -> void:
	var stream := load(BGM_PATH) as AudioStreamOggVorbis
	_ok(stream != null, "可加载为 AudioStreamOggVorbis")
	if stream == null:
		return
	_ok(stream.loop, "loop 已在导入参数中开启（否则循环播放会静默停止）")
	_ok(not bool(stream.loop_offset), "loop_offset 应为 0（接缝已在素材内烘焙）")
	var length: float = stream.get_length()
	_ok(absf(length - EXPECT_LENGTH) <= LENGTH_TOL,
		"时长 %.2fs 应接近 %.1fs" % [length, EXPECT_LENGTH])
	# AudioStreamOggVorbis 不暴露 mix_rate / stereo（采样率由素材与导入决定，已在构建期用 ffprobe 校验）
	_ok(length > 60.0, "应为整曲而非短循环，实际 %.2fs" % length)


func _check_buses() -> void:
	var music: int = AudioServer.get_bus_index(AudioManager.BUS_MUSIC)
	var sfx: int = AudioServer.get_bus_index(AudioManager.BUS_SFX)
	_ok(music > 0, "总线布局含 Music（索引 %d）" % music)
	_ok(sfx > 0, "总线布局含 SFX（索引 %d）" % sfx)
	if music > 0:
		_ok(AudioServer.get_bus_send(music) == "Master", "Music 送 Master")
		_ok(is_equal_approx(AudioServer.get_bus_volume_db(music), AudioManager.MUSIC_BASE_DB),
			"Music 默认停在 %.1f dB 余量，实际 %.2f" % [AudioManager.MUSIC_BASE_DB,
				AudioServer.get_bus_volume_db(music)])
	if sfx > 0:
		_ok(AudioServer.get_bus_send(sfx) == "Master", "SFX 送 Master")


func _check_volume_curve() -> void:
	_ok(AudioManager.DEFAULT_MUSIC_VOLUME == 0.65, "音乐默认音量 0.65")
	_ok(AudioManager.DEFAULT_SFX_VOLUME == 0.8, "音效默认音量 0.8")
	# 0 必须直接静音：log(0) 会算出 -inf，落到总线上等于「永远不出声」且不可逆
	_ok(AudioManager.volume_to_db(0.0) == AudioManager.MUTE_DB, "音量 0 映射为静音 dB")
	_ok(is_equal_approx(AudioManager.volume_to_db(1.0), 0.0), "音量 1 映射为 0 dB")
	_ok(absf(AudioManager.volume_to_db(0.5) + 6.0206) < 0.01, "音量 0.5 ≈ -6.02 dB")
	_ok(is_equal_approx(AudioManager.music_db(1.0), AudioManager.MUSIC_BASE_DB),
		"音乐满音量 = 基础余量 %.1f dB" % AudioManager.MUSIC_BASE_DB)
	_ok(absf(AudioManager.sfx_db(0.8) + 1.938) < 0.01, "音效 0.8 ≈ -1.94 dB（无基础余量）")
	# 越界值一律夹取：滑块之外的调用方传错也不能把总线推到 +inf
	_ok(is_equal_approx(AudioManager.volume_to_db(2.0), AudioManager.volume_to_db(1.0)),
		"音量 >1 夹取到 1")
	_ok(AudioManager.volume_to_db(-1.0) == AudioManager.MUTE_DB, "音量 <0 夹取为静音")


## 结算降音量：作用在播放器 volume_db 上，不能改总线（否则滑块读数会被污染）
func _check_duck() -> void:
	_ok(AudioManager.DUCK_DB < 0.0 and AudioManager.DUCK_DB >= -12.0,
		"duck 幅度 %.1f dB 应落在 0~-12（压太狠等于关掉音乐）" % AudioManager.DUCK_DB)
	_ok(AudioManager.DUCK_IN_SEC < AudioManager.DUCK_OUT_SEC,
		"压低应快于恢复（%.2fs < %.2fs）" % [AudioManager.DUCK_IN_SEC, AudioManager.DUCK_OUT_SEC])
	# 不入树的实例不会创建播放器，只验证目标 dB 的推导
	var am = AudioManager.new()
	_ok(is_zero_approx(am._rest_db()), "正常播放目标为 0 dB")
	am.music_ducked = true
	_ok(is_equal_approx(am._rest_db(), AudioManager.DUCK_DB),
		"duck 时播放目标为 %.1f dB" % AudioManager.DUCK_DB)
	am.music_ducked = false
	am.free()
