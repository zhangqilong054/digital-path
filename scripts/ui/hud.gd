## 竖屏 HUD：标题页 / 顶部信息栏 / 底部操作栏 / 设置面板 / 提示气泡 / 通关、失败、重开确认弹窗。
## 由 GameController 统一转发指针事件（handle_pointer），避免全屏 Control 吃掉棋盘输入。
## 所有文字用 SystemFont 回退链，原生支持中文。

extends Control

const NPTheme = preload("res://scripts/ui/theme.gd")
const Rules = preload("res://scripts/core/rules.gd")
const Overlay = preload("res://scripts/ui/overlay.gd")

const TEX_HEART := "res://assets/textures/heart.png"
const LIFE_PULSE_DUR := 0.26
const LIFE_ERROR_DUR := 0.75

var _layout: Dictionary
var _cb: Dictionary = {}

var title: String = "第 1 关"
var timer_text: String = "0.0s"
## 状态栏拆成三段而不是一个拼接串：窄屏要按优先级丢段，而不是整体截成「钥匙 …」
## 显示顺序固定为 时间 · 钥匙 · 锁状态；丢弃顺序为 锁状态 → 时间 → 钥匙（钥匙最后丢）
var status_time: String = ""
var status_keys: String = ""
var status_lock: String = ""
var meta_lower: String = ""
# 特殊关玩法提示行（普通关为空串 → 显示默认「从 1 连到 100」）
var rule_tag: String = ""

var _progress_filled: int = 0
var _progress_linked: int = 0
var _progress_total: int = 100
var _segments: Array = []

var lives_current: int = Rules.MAX_ERRORS
var lives_total: int = Rules.MAX_ERRORS
var hint_remaining: int = Rules.HINT_BUDGET
var sound_on: bool = true
var music_on: bool = true
var vibration_on: bool = true
var music_volume: float = 0.65
var sfx_volume: float = 0.8
var stars: int = 0
var undo_enabled: bool = true
var next_visible: bool = false

var toast_text: String = ""
var toast_left: float = 0.0

## 弹窗统一收成一份状态：kind 决定长什么样（见 overlay.gd），data 供其取数，cb 存回调键。
## 同一时刻最多一个弹窗，因此不再需要三组布尔互斥。
var _modal: String = ""
var _modal_data: Dictionary = {}
var _modal_cb: Dictionary = {}

## 标题页：一个「第 xxx 关」开始按钮 + 设置入口。显示的是顺序关卡号，由控制器给定。
var title_visible: bool = false
var title_level_no: int = 0
var settings_visible: bool = false
var settings_from_title: bool = false

var _btns: Dictionary = {}
var _tex_heart: Texture2D = null
var _life_pulse: float = 0.0
var _star_pulse: float = 0.0
var _life_error_index: int = -1
var _life_error_t: float = 0.0
## 正在拖动的音量滑块下标（0 音乐 / 1 音效），-1 表示没在拖
var _vol_drag: int = -1
## 按下态：只改绘制缩放，不动 _btns 的 rect（触控命中必须与绘制矩形一致）
var _pressed_key: String = ""
var _pressed_t: float = 0.0
const PRESS_DUR := 0.08


func setup(l: Dictionary, callbacks: Dictionary) -> void:
	_layout = l
	_cb = callbacks
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if ResourceLoader.exists(TEX_HEART):
		_tex_heart = load(TEX_HEART)
	_rebuild_buttons()
	queue_redraw()


func blocks_board() -> bool:
	return not _modal.is_empty() or title_visible or settings_visible


## 是否有模态弹窗（通关 / 失败 / 重开确认）。控制器据此把背景音乐临时压低，
## 与 blocks_board() 区分开：标题页和设置面板不算「结算」。
func has_modal() -> bool:
	return not _modal.is_empty()


func _call(key: String, arg: Variant = null) -> void:
	if not _cb.has(key):
		return
	var fn: Callable = _cb[key]
	if not fn.is_valid():
		return
	if arg == null:
		fn.call()
	else:
		fn.call(arg)


# ---------- 状态更新 ----------

func set_title(text: String) -> void:
	title = text
	queue_redraw()


func set_timer(seconds: float, total: Variant = null) -> void:
	timer_text = "%.1fs" % seconds
	if total != null:
		timer_text += "  ·  %s" % str(total)
	queue_redraw()


## 状态栏三段 + 下方说明行。三段分开传是为了让 status_text() 能按宽度整段丢弃，
## 而不是把「★ 1:50 · 钥匙 1/2 · 锁未开」硬截成「★ 1:50 · 钥匙 …」（关键信息丢失）。
func set_status_parts(time_text: String, keys_text: String, lock_text: String, lower: String) -> void:
	status_time = time_text
	status_keys = keys_text
	status_lock = lock_text
	meta_lower = lower
	queue_redraw()


func set_info_lines(upper: String, lower: String) -> void:
	# 兼容旧调用：整串当「时间」段，不参与降级
	status_time = upper
	status_keys = ""
	status_lock = ""
	meta_lower = lower
	queue_redraw()


## 按可用宽度选出最完整的形态：全量 → 去锁状态 → 只剩钥匙数。
## 只要「钥匙 n/m」本身放得下就绝不返回省略号。
func status_text(avail: float) -> String:
	var candidates: Array[String] = []
	var full: String = _join_status([status_time, status_keys, status_lock])
	var no_lock: String = _join_status([status_time, status_keys])
	if not full.is_empty():
		candidates.append(full)
	if not no_lock.is_empty() and no_lock != full:
		candidates.append(no_lock)
	if not status_keys.is_empty() and status_keys != no_lock:
		candidates.append(status_keys)
	for cand in candidates:
		if _status_w(cand) <= avail:
			return cand
	if candidates.is_empty():
		return ""
	return NPTheme.fit_text(candidates[candidates.size() - 1], 16, avail)


func _join_status(parts: Array) -> String:
	var kept: Array[String] = []
	for p in parts:
		var s: String = String(p)
		if not s.is_empty():
			kept.append(s)
	return " · ".join(kept)


func _status_w(text: String) -> float:
	return NPTheme.font(NPTheme.WEIGHT_BODY).get_string_size(
		text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x


## 特殊关玩法提示：非空时替代「从 1 连到 100」
func set_rule_tag(tag: String) -> void:
	rule_tag = tag
	queue_redraw()


func _gameplay_line() -> String:
	if rule_tag.is_empty():
		return "从 1 连到 100 · 八方向相邻"
	return "%s · 八方向相邻" % rule_tag


## 玩法说明的公开文案：进场时作为一次性 toast 展示（顶区不再常驻这条）
func gameplay_line() -> String:
	return _gameplay_line()


func set_progress(filled: int, segs: Array, linked: int, total: int) -> void:
	_progress_filled = filled
	_progress_linked = linked
	_progress_total = total
	_segments = segs.duplicate()
	queue_redraw()


func set_lives(remaining: int, total: int) -> void:
	if remaining > lives_current:
		_life_error_index = -1
		_life_error_t = 0.0
	lives_current = remaining
	lives_total = total
	queue_redraw()


func set_hint_count(remaining: int) -> void:
	hint_remaining = remaining
	_rebuild_buttons()
	queue_redraw()


func set_undo_enabled(enabled: bool) -> void:
	if undo_enabled == enabled:
		return
	undo_enabled = enabled
	_rebuild_buttons()
	queue_redraw()


func set_settings(music: bool, sfx: bool, vibration: bool,
		music_vol: float = -1.0, sfx_vol: float = -1.0) -> void:
	music_on = music
	sound_on = sfx
	vibration_on = vibration
	# 负值表示「本次不更新音量」，供只想刷新开关的调用方使用
	if music_vol >= 0.0:
		music_volume = clampf(music_vol, 0.0, 1.0)
	if sfx_vol >= 0.0:
		sfx_volume = clampf(sfx_vol, 0.0, 1.0)
	queue_redraw()


func set_stars(value: int) -> void:
	stars = clampi(value, 0, 3)
	queue_redraw()


func show_next(is_visible: bool) -> void:
	if next_visible == is_visible:
		return
	next_visible = is_visible
	_rebuild_buttons()
	queue_redraw()


func show_toast(text: String) -> void:
	toast_text = text
	toast_left = 1.2
	queue_redraw()


## 扣血反馈：lost_index 是刚失去的那颗心（0 起），会抖动放大并打叉。
func pulse_lives(lost_index: int = -1) -> void:
	_life_pulse = LIFE_PULSE_DUR
	_life_error_index = lost_index
	_life_error_t = LIFE_ERROR_DUR
	queue_redraw()


## 三星整体动效时长：最后一颗在 0.12+0.16 = 0.28s 收完，留 0.06 余量
const STAR_PULSE_DUR := 0.34


func pulse_stars() -> void:
	_star_pulse = STAR_PULSE_DUR
	queue_redraw()


## 棋盘尺寸变化时只重排几何：保留回调与当前状态，供控制器在换棋盘尺寸时调用
func relayout(l: Dictionary) -> void:
	_layout = l
	_rebuild_buttons()
	queue_redraw()


func hide_all() -> void:
	hide_finish()
	hide_fail()
	hide_confirm()
	hide_settings()


# ---------- 页面 / 弹窗 ----------

func show_title(level_no: int) -> void:
	hide_all()
	title_level_no = level_no
	title_visible = true
	_rebuild_buttons()
	queue_redraw()


func show_game() -> void:
	title_visible = false
	settings_visible = false
	_vol_drag = -1
	_rebuild_buttons()
	queue_redraw()


func show_settings(from_title: bool) -> void:
	settings_from_title = from_title
	settings_visible = true
	_rebuild_buttons()
	queue_redraw()


func hide_settings() -> void:
	if not settings_visible:
		return
	settings_visible = false
	_vol_drag = -1
	_rebuild_buttons()
	queue_redraw()


func _on_settings_toggle(i: int) -> void:
	match i:
		0:
			_call("toggle_music")
		1:
			_call("toggle_sound")
		2:
			_call("toggle_vibration")


func show_finish(
	seconds: float, linked: int, total: int,
	on_next: Callable, on_replay: Callable,
	value: int = -1, has_next: bool = true,
) -> void:
	if value >= 0:
		stars = clampi(value, 0, 3)
	_modal = "finish"
	_modal_data = {
		"seconds": seconds, "linked": linked, "total": total,
		"has_next": has_next,
	}
	_modal_cb = {"next": on_next, "replay": on_replay}
	settings_visible = false
	_rebuild_buttons()
	queue_redraw()


func hide_finish() -> void:
	_close_modal("finish")


func show_fail(on_retry: Callable) -> void:
	_modal = "fail"
	_modal_data = {"max_errors": Rules.MAX_ERRORS}
	_modal_cb = {"retry": on_retry}
	settings_visible = false
	_rebuild_buttons()
	queue_redraw()


func hide_fail() -> void:
	_close_modal("fail")


func show_confirm(message: String, on_ok: Callable) -> void:
	_modal = "confirm"
	_modal_data = {"message": message}
	_modal_cb = {"ok": on_ok}
	settings_visible = false
	_rebuild_buttons()
	queue_redraw()


func hide_confirm() -> void:
	_close_modal("confirm")


## 首关三步引导。step 从 1 起；「下一步」与「跳过」都只是回调，
## 由 controller 决定是翻页还是收尾（HUD 不持有「看过没看过」这种跨局状态）。
func show_tutorial(step: int, on_next: Callable, on_skip: Callable) -> void:
	_modal = "tutorial"
	_modal_data = {"step": step}
	_modal_cb = {"next": on_next, "skip": on_skip}
	settings_visible = false
	_rebuild_buttons()
	queue_redraw()


func hide_tutorial() -> void:
	_close_modal("tutorial")


## 只关掉指定的那一类弹窗，避免关错别的弹窗；不带参数则无条件关闭
func _close_modal(kind: String = "") -> void:
	if not kind.is_empty() and _modal != kind:
		return
	if _modal.is_empty():
		return
	_modal = ""
	_modal_data = {}
	_modal_cb = {}
	_rebuild_buttons()
	queue_redraw()


## 当前弹窗的描述（供绘制与按钮几何共用），无弹窗时为空字典
func _modal_spec() -> Dictionary:
	if _modal.is_empty() or _layout.is_empty():
		return {}
	var data: Dictionary = _modal_data.duplicate()
	data["stars"] = stars
	data["star_pulse"] = _star_pulse
	# 逐颗出现要的是「已过时间」，不是剩余时间（overlay 负责算每颗的进度）
	data["star_elapsed"] = STAR_PULSE_DUR - _star_pulse
	return Overlay.spec(_modal, float(_layout["w"]), float(_layout["h"]), data)


func _modal_call(key: String) -> void:
	var cb: Callable = _modal_cb.get(key, Callable())
	_close_modal()
	if cb.is_valid():
		cb.call()


func _process(delta: float) -> void:
	var dirty: bool = false
	if toast_left > 0.0:
		toast_left = maxf(0.0, toast_left - delta)
		dirty = true
	if _life_pulse > 0.0:
		_life_pulse = maxf(0.0, _life_pulse - delta)
		dirty = true
	if _life_error_t > 0.0:
		_life_error_t = maxf(0.0, _life_error_t - delta)
		dirty = true
		if _life_error_t <= 0.0:
			_life_error_index = -1
	if _star_pulse > 0.0:
		_star_pulse = maxf(0.0, _star_pulse - delta)
		dirty = true
	if _pressed_t > 0.0:
		_pressed_t = maxf(0.0, _pressed_t - delta)
		if _pressed_t <= 0.0:
			_pressed_key = ""
		dirty = true
	if dirty:
		queue_redraw()


# ---------- 按钮几何 ----------

func _btn(
	btn_key: String, cx: float, cy: float, w: float, h: float, text: String,
	enabled: bool = true, primary: bool = false, danger: bool = false,
) -> void:
	_btns[btn_key] = {
		"key": btn_key,
		"rect": Rect2(cx - w / 2.0, cy - h / 2.0, w, h),
		"text": text,
		"enabled": enabled,
		"primary": primary,
		"danger": danger,
	}


## 设置面板的尺寸与行位：三行开关（56 高），音乐 / 音效各带一条滑块（32 高）。
## 行距 96 = 28 行间空隙 + 滑块 32 + 4，保证滑块不与上下开关行的命中矩形重叠。
## 面板宽度自适应 min(620, w-40)：行宽 = 面板宽 - 100，滑块宽 = 行宽 - 180，
## 三个几何量都由面板宽推导，窄屏不再写死 620。
func _panel_w() -> float:
	return minf(620.0, float(_layout["w"]) - 40.0)


func _row_w() -> float:
	return _panel_w() - 100.0


func _settings_metrics() -> Dictionary:
	var w: float = float(_layout["w"])
	var h: float = float(_layout["h"])
	var has_actions: bool = not settings_from_title
	var panel_w: float = _panel_w()
	var panel_h: float = 444.0 if has_actions else 364.0
	var top: float = roundf(h / 2.0 - panel_h / 2.0)
	return {
		"panel": Rect2(w / 2.0 - panel_w / 2.0, top, panel_w, panel_h),
		"title_y": top + 50.0,
		"row0_y": top + 120.0,
		"row_step": 96.0,
		"vol_dy": 48.0,
		"actions_y": top + 392.0,
		"row_w": _row_w(),
	}


## 滑块几何全由行宽推导，右侧百分比区先占位再给轨道剩余空间。
## 旧版 maxf(80, row_w-180) 在 w<400 时把轨道推进百分比区（360 宽重叠 36px），
## 而且百分比宽度写死 56 也放不进窄屏。现在百分比 44 宽 + 24 右距，轨道拿剩下的。
const VOL_LABEL_W := 96.0   # 左侧文字区（与开关行文字对齐）
const VOL_PCT_W := 44.0     # 「100%」四字符在 18px 下约 40，留 4 余量
const VOL_PCT_GAP := 24.0   # 百分比右边缘距行右边界
const VOL_TRACK_GAP := 12.0 # 轨道与百分比之间的净空
const VOL_MIN_TRACK := 40.0


## 滑块的视觉轨道：与开关行左侧文字对齐，右侧先让出百分比区
func _vol_bar_rect(row_rect: Rect2) -> Rect2:
	var x: float = row_rect.position.x + VOL_LABEL_W
	var pct_left: float = row_rect.end.x - VOL_PCT_GAP - VOL_PCT_W
	var bw: float = maxf(VOL_MIN_TRACK, pct_left - VOL_TRACK_GAP - x)
	return Rect2(x, row_rect.position.y + row_rect.size.y / 2.0 - 5.0, bw, 10.0)


## 百分比文字的矩形（右对齐落在它自己的区间里，永不与轨道相交）
func _vol_pct_rect(row_rect: Rect2) -> Rect2:
	return Rect2(row_rect.end.x - VOL_PCT_GAP - VOL_PCT_W,
		row_rect.position.y + row_rect.size.y / 2.0 - 5.0, VOL_PCT_W, 10.0)


func _add_settings_buttons() -> void:
	var w: float = float(_layout["w"])
	var m: Dictionary = _settings_metrics()
	var rw: float = float(m["row_w"])
	for i in range(3):
		_btn("set_row_%d" % i, w / 2.0,
			float(m["row0_y"]) + float(i) * float(m["row_step"]), rw, 56.0, "")
	# 滑块挂在「音乐」「音效」两行下面；震动没有音量
	for i in range(2):
		_btn("set_vol_%d" % i, w / 2.0,
			float(m["row0_y"]) + float(i) * float(m["row_step"]) + float(m["vol_dy"]),
			rw, 32.0, "")
	if not settings_from_title:
		var ay: float = float(m["actions_y"])
		var bw: float = minf(220.0, (rw - 24.0) / 2.0)
		_btn("set_restart", w / 2.0 - bw / 2.0 - 12.0, ay, bw, 64.0, "重新开始")
		# 破坏性操作降为次级样式：灰底 + 红字 + 淡红描边，不再是金色主按钮
		_btn("set_exit", w / 2.0 + bw / 2.0 + 12.0, ay, bw, 64.0, "退出关卡", true, false, true)


func _rebuild_buttons() -> void:
	_btns.clear()
	if _layout.is_empty():
		return
	var w: float = float(_layout["w"])
	var h: float = float(_layout["h"])
	var top_y: float = float(_layout["top_y"])
	var footer_y: float = float(_layout["footer_y"])

	if title_visible:
		_btn("title_start", w / 2.0, float(_layout["title_btn_y"]), 320.0, 96.0,
			"开始第 %d 关" % title_level_no, true, true)
		_btn("title_settings", w / 2.0, float(_layout["title_btn2_y"]), 240.0, 64.0, "设置")
		if settings_visible:
			_add_settings_buttons()
		return

	# 标题栏左侧：设置按钮 64×44，与关卡标题同一基线
	_btn("settings", 52.0, top_y, 64.0, 44.0, "设置")

	# 底栏只放高频操作：撤销 + 提示（重开收进设置面板），通关后追加「下一关」
	var active: Array = ["undo", "hint"]
	if next_visible:
		active.append("next")
	var gap: float = 16.0
	var bw: float = minf(220.0, (w - 48.0 - gap * float(active.size() - 1)) / float(active.size()))
	var bh: float = float(_layout.get("footer_h", 68.0))
	var total: float = active.size() * bw + (active.size() - 1) * gap
	var start_x: float = w / 2.0 - total / 2.0 + bw / 2.0
	for i in range(active.size()):
		var btn_key: String = active[i]
		var text: String = {
			"undo": "撤销",
			"hint": "提示 (%d)" % maxi(hint_remaining, 0), "next": "下一关",
		}[btn_key]
		var enabled: bool = undo_enabled if btn_key == "undo" else (hint_remaining > 0 if btn_key == "hint" else true)
		_btn(btn_key, start_x + i * (bw + gap), footer_y, bw, bh, text, enabled, btn_key == "next")

	if not _modal.is_empty():
		var spec: Dictionary = _modal_spec()
		for b in spec.get("buttons", []):
			_btn(String(b["key"]), w / 2.0 + float(b["dx"]), float(b["y"]),
				float(b["w"]), float(b["h"]), String(b["label"]), true,
				bool(b["primary"]), bool(b.get("danger", false)))

	if settings_visible:
		_add_settings_buttons()


# ---------- 指针命中 ----------

## 返回 true 表示本次按下已被 UI 消费，棋盘不应再处理。
func handle_pointer(pos: Vector2, pressed: bool) -> bool:
	if not pressed:
		return false
	if settings_visible:
		for key in _keys_with_prefix("set_"):
			if not _btns[key]["rect"].has_point(pos):
				continue
			if key.begins_with("set_row_"):
				_press_feedback(key)
				_on_settings_toggle(key.substr(8).to_int())
			elif key.begins_with("set_vol_"):
				var idx: int = key.substr(8).to_int()
				_vol_drag = idx
				_apply_vol(idx, pos)
			else:
				_press_feedback(key)
				_on_button(key)
			return true
		hide_settings()
		return true
	for btn_key in _allowed_buttons():
		var info: Dictionary = _btns[btn_key]
		if not info["enabled"] or not info["rect"].has_point(pos):
			continue
		_press_feedback(btn_key)
		_on_button(btn_key)
		return true
	# 弹窗遮罩本身也吞掉点击，避免穿透到棋盘
	return blocks_board()


## 按下反馈：只记一个短暂缩放标记，按钮 rect 一律不动（触控契约见 verify_visual）
func _press_feedback(btn_key: String) -> void:
	_pressed_key = btn_key
	_pressed_t = PRESS_DUR
	queue_redraw()


## 拖动中的滑块更新；返回 true 表示本次移动已被 UI 消费。
func handle_pointer_move(pos: Vector2) -> bool:
	if not settings_visible or _vol_drag < 0:
		return false
	_apply_vol(_vol_drag, pos)
	return true


## 松手结束拖动。调用方即使拿到 false 也必须自行复位「按下已消费」标记。
func handle_pointer_release() -> bool:
	if _vol_drag < 0:
		return false
	_vol_drag = -1
	return true


## 把横坐标映射成 0–1（按 0.01 吸附），再交给控制器写盘并更新总线
func _apply_vol(idx: int, pos: Vector2) -> void:
	var key: String = "set_vol_%d" % idx
	if not _btns.has(key):
		return
	var bar: Rect2 = _vol_bar_rect(_btns[key]["rect"])
	var v: float = clampf((pos.x - bar.position.x) / bar.size.x, 0.0, 1.0)
	v = snappedf(v, 0.01)
	if idx == 0:
		music_volume = v
		_call("set_music_volume", v)
	else:
		sfx_volume = v
		_call("set_sfx_volume", v)
	queue_redraw()


## 当前屏幕上可点的按钮：标题页 / 弹窗各自只认自己的按钮键
func _allowed_buttons() -> Array:
	if title_visible:
		return _keys_with_prefix("title_")
	if not _modal.is_empty():
		var out: Array = []
		for b in _modal_spec().get("buttons", []):
			out.append(String(b["key"]))
		return out
	return _btns.keys()


func _keys_with_prefix(prefix: String) -> Array:
	var out: Array = []
	for key in _btns.keys():
		if String(key).begins_with(prefix):
			out.append(key)
	return out


func _on_button(btn_key: String) -> void:
	match btn_key:
		"title_start":
			_call("start_title_level")
		"title_settings":
			show_settings(true)
		"settings":
			show_settings(false)
		"set_restart":
			hide_settings()
			_call("restart")
		"set_exit":
			hide_settings()
			_call("exit_level")
		"undo":
			_call("undo")
		"restart":
			_call("restart")
		"hint":
			_call("hint")
		"next":
			_call("next")
		"f_next":
			_modal_call("next")
		"f_replay":
			_modal_call("replay")
		"f_home":
			_close_modal()
			_call("exit_level")
		"fail_retry":
			_modal_call("retry")
		"fail_home":
			_close_modal()
			_call("exit_level")
		"confirm_cancel":
			_close_modal()
		"confirm_ok":
			_modal_call("ok")
		"tut_next":
			_modal_call("next")
		"tut_skip":
			_modal_call("skip")


# ---------- 绘制 ----------

func _draw_overlay() -> void:
	# 遮罩要盖满视口：HUD 本身只有 720 宽，宽屏时两侧也必须压暗
	var vw: float = get_viewport().get_visible_rect().size.x
	var ox: float = float(_layout.get("x", 0.0))
	draw_rect(Rect2(-ox, 0, maxf(vw, size.x), size.y), NPTheme.color(NPTheme.OVERLAY_DIM, 0.65))


func _draw() -> void:
	if _layout.is_empty():
		return
	if title_visible:
		_draw_title()
		if settings_visible:
			_draw_settings()
		return
	var w: float = float(_layout["w"])
	var top_y: float = float(_layout["top_y"])
	var row2_y: float = float(_layout["row2_y"])
	var bar_y: float = float(_layout["bar_y"])
	var label_y: float = float(_layout["label_y"])

	# ── A 标题栏：设置 64×44 | 第 N 关 | 计时（右对齐）
	var title_w: float = w - 200.0
	NPTheme.text_centered(self, Vector2(w / 2.0, top_y),
		NPTheme.fit_text(title, 34, title_w, NPTheme.WEIGHT_BOLD), 34,
		NPTheme.color(NPTheme.TEXT_DARK), title_w, NPTheme.WEIGHT_BOLD)
	NPTheme.text_right(self, w - 20.0, top_y, timer_text, 24,
		NPTheme.color(NPTheme.TEXT_DIM), 110.0)

	# ── B 状态栏：爱心（左上） + 目标 / 道具短标签
	var err_p: float = clampf(_life_error_t / LIFE_ERROR_DUR, 0.0, 1.0)
	if err_p > 0.0:
		# 扣血瞬间整排爱心背后闪一层红色，明确提示「刚刚错了」
		NPTheme.box(self, Rect2(12.0, row2_y - 25.0, float(lives_total) * 30.0 + 8.0, 50.0), 12,
			NPTheme.color(NPTheme.ERROR_BG, 0.32 * err_p), Color(1.0, 1.0, 1.0, 0.0), 0.0)
	for i in range(lives_total):
		var lost: bool = i >= lives_current
		var is_err: bool = i == _life_error_index and err_p > 0.0
		var cx: float = 20.0 + 15.0 + i * 30.0
		var s: float = 1.0
		if is_err:
			cx += sin(_life_error_t * 70.0) * 4.0 * err_p
			s = 1.0 + 0.7 * err_p * err_p
		elif _life_pulse > 0.0:
			s = 1.0 + 0.28 * sin((LIFE_PULSE_DUR - _life_pulse) / LIFE_PULSE_DUR * PI)
		var side: float = 26.0 * s
		if _tex_heart != null:
			var tint: Color = NPTheme.color("#FFFFFF") if is_err else (
				NPTheme.color(NPTheme.HEART_FULL) if not lost else NPTheme.color(NPTheme.HEART_EMPTY, 0.95))
			draw_texture_rect(_tex_heart, Rect2(cx - side / 2.0, row2_y - side / 2.0, side, side), false, tint)
		else:
			var c: Color = NPTheme.color("#FFFFFF") if is_err else (
				NPTheme.color(NPTheme.HEART_FULL) if not lost else NPTheme.color(NPTheme.HEART_EMPTY, 0.95))
			draw_circle(Vector2(cx, row2_y - 3.0), 5.2 * s, c)
		if lost:
			# 已失去的爱心打叉，不只是一点变灰
			var arm: float = side * 0.28
			var cross_col: Color = NPTheme.color(NPTheme.ERROR_BG if is_err else NPTheme.TEXT_DARK)
			draw_line(Vector2(cx - arm, row2_y - arm), Vector2(cx + arm, row2_y + arm), cross_col, 3.0)
			draw_line(Vector2(cx + arm, row2_y - arm), Vector2(cx - arm, row2_y + arm), cross_col, 3.0)
		if is_err:
			draw_arc(Vector2(cx, row2_y), side * 0.72, 0.0, TAU, 24,
				NPTheme.color(NPTheme.ERROR_BG, 0.9 * err_p), 3.0)
			NPTheme.text_centered(self, Vector2(cx, row2_y - 24.0), "-1", 20,
				NPTheme.color(NPTheme.ERROR_BG, err_p), 40.0)
	# 目标 / 道具：接在爱心右侧，按真实可用宽度整段降级（旧代码的 120 下限在窄屏是谎报宽度）
	var meta_x: float = 20.0 + float(lives_total) * 30.0 + 16.0
	var meta_w: float = maxf(0.0, w - 140.0 - meta_x)
	var status: String = status_text(meta_w)
	if not status.is_empty():
		NPTheme.text_left(self, meta_x, row2_y, status, 16,
			NPTheme.color(NPTheme.TEXT_DIM), meta_w)

	# ── C 进度：双色条 + 右侧百分比，说明行在下方（toast 出现时淡出）
	var label_alpha: float = 1.0
	if toast_left > 0.0:
		label_alpha = 1.0 - clampf((1.2 - toast_left) / 0.12, 0.0, 1.0)
	_draw_progress(bar_y, label_y, label_alpha)
	if toast_left > 0.0:
		_draw_toast(w)

	# 弹窗按钮归弹窗自己画（顺序压在遮罩之上），这里只画常驻按钮
	var modal_spec: Dictionary = _modal_spec()
	var modal_keys: Dictionary = {}
	for b in modal_spec.get("buttons", []):
		modal_keys[String(b["key"])] = true
	for btn_key in _btns.keys():
		if modal_keys.has(btn_key) or btn_key.begins_with("set_") or btn_key.begins_with("title_"):
			continue
		_draw_button(_btns[btn_key])

	_draw_modal(modal_spec)
	if settings_visible:
		_draw_settings()


## 弹窗绘制：遮罩由 HUD 负责，面板/文字由 overlay 负责，按钮沿用统一按钮画法
func _draw_modal(spec: Dictionary) -> void:
	if spec.is_empty():
		return
	_draw_overlay()
	Overlay.draw(self, spec)
	for b in spec.get("buttons", []):
		var key: String = String(b["key"])
		if _btns.has(key):
			_draw_button(_btns[key])


func _draw_title() -> void:
	var w: float = float(_layout["w"])
	var h: float = float(_layout["h"])
	# 标题用字距而不是全角空格：「数 字 路 径」→「数字路径」+ tracking 4
	NPTheme.text_centered_tracked(self, Vector2(w / 2.0, float(_layout["title_y"])),
		"数字路径", 58, NPTheme.color(NPTheme.TEXT_DARK), 4.0, NPTheme.WEIGHT_BOLD)
	NPTheme.text_centered(self, Vector2(w / 2.0, float(_layout["title_sub_y"])),
		"从 1 连到 100", 22, NPTheme.color(NPTheme.TEXT_DIM))
	NPTheme.text_centered(self, Vector2(w / 2.0, float(_layout["title_caption_y"])),
		"八方向相邻的数字解谜", 18, NPTheme.color(NPTheme.TEXT_MUTED))
	_draw_button(_btns["title_start"])
	_draw_button(_btns["title_settings"])
	NPTheme.text_centered(self, Vector2(w / 2.0, h - 46.0),
		"本次为第 %d 关" % title_level_no, 14, NPTheme.color(NPTheme.TEXT_MUTED))


func _draw_settings() -> void:
	_draw_overlay()
	var w: float = float(_layout["w"])
	var m: Dictionary = _settings_metrics()
	var panel: Rect2 = m["panel"]
	NPTheme.soft_shadow(self, panel, 20.0, Vector2(0, 2), 2.0, 1.0)
	NPTheme.box(self, panel, 20.0, NPTheme.color(NPTheme.BTN_BG), NPTheme.color(NPTheme.BORDER), 3.0)
	NPTheme.text_centered_tracked(self, Vector2(w / 2.0, float(m["title_y"])),
		"设置", 38, NPTheme.color(NPTheme.TEXT_DARK), 6.0, NPTheme.WEIGHT_BOLD)
	var labels: Array = ["音乐", "音效", "震动"]
	var states: Array = [music_on, sound_on, vibration_on]
	for i in range(3):
		var key: String = "set_row_%d" % i
		if not _btns.has(key):
			continue
		var r: Rect2 = _btns[key]["rect"]
		# 不再画独立白卡：分组靠 1px BORDER 底线（「声音」音乐/音效 → 「反馈」震动）
		if i == 2:
			var dy: float = r.position.y - 30.0
			draw_line(Vector2(r.position.x, dy), Vector2(r.end.x, dy), NPTheme.color(NPTheme.BORDER, 0.85), 1.0)
		NPTheme.text_left(self, r.position.x + 28.0, r.position.y + r.size.y / 2.0,
			String(labels[i]), 24, NPTheme.color(NPTheme.TEXT_DARK), 120.0)
		var on: bool = bool(states[i])
		var tw: float = 44.0
		var th: float = 24.0
		var tg := Rect2(r.end.x - 24.0 - tw, r.position.y + (r.size.y - th) / 2.0, tw, th)
		NPTheme.round_rect(self, tg, th / 2.0,
			NPTheme.color(NPTheme.PRIMARY_BG if on else NPTheme.TOGGLE_OFF))
		var knob_r: float = 10.0
		var kx: float = tg.end.x - 2.0 - knob_r if on else tg.position.x + 2.0 + knob_r
		draw_circle(Vector2(kx, tg.position.y + th / 2.0), knob_r, NPTheme.color(NPTheme.PAPER))
	# 音量滑块：10 高轨道 + PRIMARY_BG 填充 + 18 钮（拖动时放大 1.15）
	for i in range(2):
		var vkey: String = "set_vol_%d" % i
		if not _btns.has(vkey):
			continue
		var vr: Rect2 = _btns[vkey]["rect"]
		var bar: Rect2 = _vol_bar_rect(vr)
		var v: float = music_volume if i == 0 else sfx_volume
		var on: bool = music_on if i == 0 else sound_on
		NPTheme.round_rect(self, bar, 5.0, NPTheme.color(NPTheme.BAR_BG))
		var fw: float = bar.size.x * clampf(v, 0.0, 1.0)
		if fw > 1.0:
			NPTheme.round_rect(self, Rect2(bar.position.x, bar.position.y, fw, bar.size.y), 5.0,
				NPTheme.color(NPTheme.PRIMARY_BG if on else NPTheme.TEXT_MUTED))
		var knob := Vector2(bar.position.x + fw, bar.position.y + bar.size.y / 2.0)
		var kr: float = 9.0 * (1.15 if _vol_drag == i else 1.0)
		draw_circle(knob, kr + 2.0, NPTheme.color(NPTheme.PAPER))
		draw_circle(knob, kr, NPTheme.color(NPTheme.PRIMARY_BG if on else NPTheme.BTN_BG_OFF))
		var pct: Rect2 = _vol_pct_rect(vr)
		NPTheme.text_right(self, pct.end.x, pct.position.y + pct.size.y / 2.0,
			"%d%%" % roundi(v * 100.0), 18,
			NPTheme.color(NPTheme.TEXT_DIM if on else NPTheme.TEXT_MUTED), VOL_PCT_W)
	if not settings_from_title:
		_draw_button(_btns["set_restart"])
		_draw_button(_btns["set_exit"])


func _draw_progress(bar_y: float, label_y: float, label_alpha: float = 1.0) -> void:
	var bw: float = float(_layout["bar_w"])
	var w: float = float(_layout["w"])
	# 右侧留 60 给百分比：数字位数变化时不会让条宽跳动
	var track_w: float = maxf(60.0, bw - 60.0)
	var track := Rect2(w / 2.0 - bw / 2.0, bar_y - 8.0, track_w, 16.0)
	NPTheme.box(self, track, 8.0, NPTheme.color(NPTheme.BAR_BG), NPTheme.color(NPTheme.BAR_BORDER), 1.0)
	var ratio_filled: float = clampf(float(_progress_filled) / float(maxi(_progress_total, 1)), 0.0, 1.0)
	var ratio_linked: float = clampf(float(_progress_linked) / float(maxi(_progress_total, 1)), 0.0, 1.0)
	# 两层语义拆开：已填 = 暖灰，已连线 = 路径蓝（与棋盘同色），对比 1.41:1 → 2.7:1
	if ratio_filled > 0.0:
		NPTheme.round_rect(self, Rect2(track.position.x, bar_y - 5.0, track_w * ratio_filled, 10.0),
			5.0, NPTheme.color(NPTheme.BAR_FILLED))
	if ratio_linked > 0.0:
		NPTheme.round_rect(self, Rect2(track.position.x, bar_y - 5.0, track_w * ratio_linked, 10.0),
			5.0, NPTheme.color(NPTheme.BAR_LINKED))
	NPTheme.text_right(self, track.end.x + 52.0, bar_y, "%d%%" % roundi(ratio_filled * 100.0),
		16, NPTheme.color(NPTheme.TEXT_DIM), 48.0)

	# 说明行只报「已连线」，线段列表删除（超长时是 `…18-…` 这样的噪声）；
	# 「还有 N 段没连」的语义由 toast 承接（见 game_controller._after_change）。
	if label_alpha <= 0.01:
		return
	var label_text: String = "已连线 %d / %d" % [_progress_linked, _progress_total]
	NPTheme.text_left(self, track.position.x, label_y, label_text, 16,
		NPTheme.color(NPTheme.TEXT_DIM, label_alpha), track_w)


## toast 浮层：压在同一行进度说明上，不预留常驻槽位（省下的 82px 已还给棋盘）
func _draw_toast(w: float) -> void:
	var tw: float = minf(560.0, w - 80.0)
	var th: float = float(_layout.get("toast_h", 40.0))
	var ty: float = float(_layout["toast_y"])
	var rect := Rect2(w / 2.0 - tw / 2.0, ty - th / 2.0, tw, th)
	NPTheme.soft_shadow(self, rect, th / 2.0, Vector2(0, 2), 2.0, 0.8)
	NPTheme.box(self, rect, th / 2.0, NPTheme.color(NPTheme.BTN_BG), NPTheme.color(NPTheme.BORDER), 2.0)
	NPTheme.text_centered(self, rect.position + rect.size / 2.0,
		NPTheme.fit_text(toast_text, 20, tw - 28.0), 20, NPTheme.color(NPTheme.TEXT_DARK), tw - 28.0)


## 绘制与命中必须同源：_draw_button 只能从这里取矩形（verify_visual 逐按钮比对）
func _button_rect(info: Dictionary) -> Rect2:
	return info["rect"]


func _draw_button(info: Dictionary) -> void:
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	var r: Rect2 = _button_rect(info)
	var primary: bool = bool(info.get("primary", false))
	var danger: bool = bool(info.get("danger", false))
	var enabled: bool = bool(info.get("enabled", true))
	var fill: Color = NPTheme.color(NPTheme.BTN_BG)
	var line: Color = NPTheme.color(NPTheme.BORDER)
	var text_col: Color = NPTheme.color(NPTheme.BTN_TEXT)
	var border_w: float = 1.5
	if primary:
		fill = NPTheme.color(NPTheme.PRIMARY_BG)
		text_col = NPTheme.color(NPTheme.PRIMARY_TEXT)
		border_w = 2.0
	elif danger:
		# 破坏性操作：灰底 + 红字 + 淡红描边，视觉权重低于主按钮
		text_col = NPTheme.color(NPTheme.DANGER_TEXT)
		line = NPTheme.color(NPTheme.DANGER_BORDER)
	elif not enabled:
		fill = NPTheme.color(NPTheme.BTN_BG_OFF)
		text_col = NPTheme.color(NPTheme.TEXT_MUTED)
	# 按下态：只缩绘制，rect 不动（触控命中 == 绘制矩形）
	var pressed: bool = String(info.get("key", "")) == _pressed_key and _pressed_t > 0.0
	if pressed:
		draw_set_transform(r.position + r.size / 2.0, 0.0, Vector2(0.97, 0.97))
		r = Rect2(-r.size / 2.0, r.size)
	if primary:
		NPTheme.soft_shadow(self, r, 12.0, Vector2(0, 2), 2.0, 0.9)
	NPTheme.box(self, r, 12.0, fill, line, border_w)
	var fs: int = 20 if int(r.size.y) <= 44 else (24 if int(r.size.y) <= 72 else 26)
	NPTheme.text_centered(self, r.position + r.size / 2.0, String(info["text"]), fs, text_col, r.size.x)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
