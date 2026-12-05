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
var meta_upper: String = ""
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
var _modal_left: int = 3
var _modal_tick: float = 0.0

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


func set_info_lines(upper: String, lower: String) -> void:
	meta_upper = upper
	meta_lower = lower
	queue_redraw()


## 特殊关玩法提示：非空时替代「从 1 连到 100」
func set_rule_tag(tag: String) -> void:
	rule_tag = tag
	queue_redraw()


func _gameplay_line() -> String:
	if rule_tag.is_empty():
		return "从 1 连到 100 · 八方向相邻"
	return "%s · 八方向相邻" % rule_tag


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


func pulse_stars() -> void:
	_star_pulse = 0.34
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
		"has_next": has_next, "left": 3,
	}
	_modal_cb = {"next": on_next, "replay": on_replay}
	settings_visible = false
	_modal_left = 3
	_modal_tick = 0.0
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
	data["left"] = _modal_left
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
	if _modal == "finish" and bool(_modal_data.get("has_next", false)):
		_modal_tick += delta
		if _modal_tick >= 1.0:
			_modal_tick -= 1.0
			_modal_left -= 1
			dirty = true
			_rebuild_buttons()
			if _modal_left <= 0:
				_modal_call("next")
				return
	if dirty:
		queue_redraw()


# ---------- 按钮几何 ----------

func _btn(btn_key: String, cx: float, cy: float, w: float, h: float, text: String, enabled: bool = true, primary: bool = false) -> void:
	_btns[btn_key] = {
		"rect": Rect2(cx - w / 2.0, cy - h / 2.0, w, h),
		"text": text,
		"enabled": enabled,
		"primary": primary,
	}


## 设置面板的尺寸与行位：三行开关（56 高），音乐 / 音效各带一条滑块（32 高）。
## 行距 96 = 28 行间空隙 + 滑块 32 + 4，保证滑块不与上下开关行的命中矩形重叠。
## 高度按「是否带功能键」收紧，避免底部留出大片空白。
func _settings_metrics() -> Dictionary:
	var w: float = float(_layout["w"])
	var h: float = float(_layout["h"])
	var has_actions: bool = not settings_from_title
	var panel_h: float = 444.0 if has_actions else 364.0
	var top: float = roundf(h / 2.0 - panel_h / 2.0)
	return {
		"panel": Rect2(w / 2.0 - 310.0, top, 620.0, panel_h),
		"title_y": top + 50.0,
		"row0_y": top + 120.0,
		"row_step": 96.0,
		"vol_dy": 48.0,
		"actions_y": top + 392.0,
	}


## 滑块的视觉轨道：与开关行左侧文字对齐，右侧留出百分比文字的位置
static func _vol_bar_rect(row_rect: Rect2) -> Rect2:
	return Rect2(row_rect.position.x + 96.0, row_rect.position.y + row_rect.size.y / 2.0 - 5.0,
		340.0, 10.0)


func _add_settings_buttons() -> void:
	var w: float = float(_layout["w"])
	var m: Dictionary = _settings_metrics()
	for i in range(3):
		_btn("set_row_%d" % i, w / 2.0,
			float(m["row0_y"]) + float(i) * float(m["row_step"]), 520.0, 56.0, "")
	# 滑块挂在「音乐」「音效」两行下面；震动没有音量
	for i in range(2):
		_btn("set_vol_%d" % i, w / 2.0,
			float(m["row0_y"]) + float(i) * float(m["row_step"]) + float(m["vol_dy"]),
			520.0, 32.0, "")
	if not settings_from_title:
		var ay: float = float(m["actions_y"])
		_btn("set_restart", w / 2.0 - 120.0, ay, 220.0, 64.0, "重新开始")
		_btn("set_exit", w / 2.0 + 120.0, ay, 220.0, 64.0, "退出关卡", true, true)


func _rebuild_buttons() -> void:
	_btns.clear()
	if _layout.is_empty():
		return
	var w: float = float(_layout["w"])
	var h: float = float(_layout["h"])
	var top_y: float = float(_layout["top_y"])
	var footer_y: float = float(_layout["footer_y"])

	if title_visible:
		_btn("title_start", w / 2.0, h * 0.54, 320.0, 96.0,
			"第 %d 关" % title_level_no, true, true)
		_btn("title_settings", w / 2.0, h * 0.54 + 108.0, 240.0, 64.0, "设置")
		if settings_visible:
			_add_settings_buttons()
		return

	_btn("settings", 68.0, top_y, 110.0, 44.0, "设置")

	var active: Array = ["undo", "restart", "hint"]
	if next_visible:
		active.append("next")
	var bw: float = 150.0
	var gap: float = 16.0
	var total: float = active.size() * bw + (active.size() - 1) * gap
	var start_x: float = w / 2.0 - total / 2.0 + bw / 2.0
	for i in range(active.size()):
		var btn_key: String = active[i]
		var text: String = {
			"undo": "撤销", "restart": "重开",
			"hint": "提示 (%d)" % maxi(hint_remaining, 0), "next": "下一关",
		}[btn_key]
		var enabled: bool = undo_enabled if btn_key == "undo" else (hint_remaining > 0 if btn_key == "hint" else true)
		_btn(btn_key, start_x + i * (bw + gap), footer_y, bw, 64.0, text, enabled, btn_key == "next")

	if not _modal.is_empty():
		var spec: Dictionary = _modal_spec()
		for b in spec.get("buttons", []):
			_btn(String(b["key"]), w / 2.0 + float(b["dx"]), float(b["y"]),
				float(b["w"]), float(b["h"]), String(b["label"]), true, bool(b["primary"]))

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
				_on_settings_toggle(key.substr(8).to_int())
			elif key.begins_with("set_vol_"):
				var idx: int = key.substr(8).to_int()
				_vol_drag = idx
				_apply_vol(idx, pos)
			else:
				_on_button(key)
			return true
		hide_settings()
		return true
	for btn_key in _allowed_buttons():
		var info: Dictionary = _btns[btn_key]
		if not info["enabled"] or not info["rect"].has_point(pos):
			continue
		_on_button(btn_key)
		return true
	# 弹窗遮罩本身也吞掉点击，避免穿透到棋盘
	return blocks_board()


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


# ---------- 绘制 ----------

func _draw_panel(cx: float, cy: float, pw: float, ph: float) -> void:
	NPTheme.box(
		self, Rect2(cx - pw / 2.0, cy - ph / 2.0, pw, ph), 24,
		NPTheme.color(NPTheme.BTN_BG), NPTheme.color(NPTheme.BORDER), 3.0
	)


func _draw_overlay() -> void:
	draw_rect(Rect2(0, 0, size.x, size.y), NPTheme.color(NPTheme.OVERLAY_DIM, 0.65))


func _draw() -> void:
	if _layout.is_empty():
		return
	if title_visible:
		_draw_title()
		if settings_visible:
			_draw_settings()
		return
	var w: float = float(_layout["w"])
	var h: float = float(_layout["h"])
	var top_y: float = float(_layout["top_y"])
	var row2_y: float = float(_layout["row2_y"])
	var bar_y: float = float(_layout["bar_y"])
	var label_y: float = float(_layout["label_y"])
	var toast_y: float = float(_layout["toast_y"])

	# 顶栏
	NPTheme.text_centered(self, Vector2(w / 2.0, top_y), title, 34, NPTheme.color(NPTheme.TEXT_DARK))
	# 第二行：爱心 / 目标 / 计时
	var err_p: float = clampf(_life_error_t / LIFE_ERROR_DUR, 0.0, 1.0)
	if err_p > 0.0:
		# 扣血瞬间整排爱心背后闪一层红色，明确提示「刚刚错了」
		NPTheme.box(self, Rect2(8.0, row2_y - 25.0, float(lives_total) * 30.0 + 12.0, 50.0), 12,
			NPTheme.color(NPTheme.ERROR_BG, 0.32 * err_p), Color(1.0, 1.0, 1.0, 0.0), 0.0)
	for i in range(lives_total):
		var lost: bool = i >= lives_current
		var is_err: bool = i == _life_error_index and err_p > 0.0
		var cx: float = 34.0 + i * 30.0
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
	NPTheme.text_centered(self, Vector2(w / 2.0, row2_y), _gameplay_line(), 18, NPTheme.color(NPTheme.TEXT_DIM), 360.0)
	NPTheme.text_centered(self, Vector2(w - 80.0, row2_y), timer_text, 28, NPTheme.color(NPTheme.TEXT_DIM), 160.0)

	_draw_progress(bar_y, label_y)
	if toast_left > 0.0:
		var tw: float = minf(560.0, w - 80.0)
		NPTheme.box(self, Rect2(w / 2.0 - tw / 2.0, toast_y - 22.0, tw, 44.0), 22,
			NPTheme.color(NPTheme.BTN_BG), NPTheme.color(NPTheme.BORDER), 2.0)
		NPTheme.text_centered(self, Vector2(w / 2.0, toast_y), toast_text, 22, NPTheme.color(NPTheme.TEXT_DARK), tw - 24.0)

	_draw_meta_line(meta_upper, float(_layout["header_bottom"]), float(_layout["board_top"]))
	_draw_meta_line(meta_lower, float(_layout["board_bottom"]), float(_layout["footer_top"]))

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
	NPTheme.text_centered(self, Vector2(w / 2.0, h * 0.30), "数 字 路 径", 58, NPTheme.color(NPTheme.TEXT_DARK))
	NPTheme.text_centered(self, Vector2(w / 2.0, h * 0.30 + 68.0),
		"从 1 连到 100 · 八方向相邻", 22, NPTheme.color(NPTheme.TEXT_DIM))
	NPTheme.text_centered(self, Vector2(w / 2.0, h * 0.42),
		"每关 %d 次错误 · %d 次提示" % [Rules.MAX_ERRORS, Rules.HINT_BUDGET], 18, NPTheme.color(NPTheme.TEXT_MUTED))
	_draw_button(_btns["title_start"])
	_draw_button(_btns["title_settings"])
	NPTheme.text_centered(self, Vector2(w / 2.0, h - 80.0),
		"点关卡按钮开始新的一局", 18, NPTheme.color(NPTheme.TEXT_MUTED))


func _draw_settings() -> void:
	_draw_overlay()
	var w: float = float(_layout["w"])
	var m: Dictionary = _settings_metrics()
	var panel: Rect2 = m["panel"]
	_draw_panel(panel.position.x + panel.size.x / 2.0, panel.position.y + panel.size.y / 2.0,
		panel.size.x, panel.size.y)
	NPTheme.text_centered(self, Vector2(w / 2.0, float(m["title_y"])), "设 置", 38, NPTheme.color(NPTheme.TEXT_DARK))
	var labels: Array = ["音乐", "音效", "震动"]
	var states: Array = [music_on, sound_on, vibration_on]
	for i in range(3):
		var key: String = "set_row_%d" % i
		if not _btns.has(key):
			continue
		var r: Rect2 = _btns[key]["rect"]
		NPTheme.box(self, r, 12.0, NPTheme.color("#FFFFFF"), NPTheme.color(NPTheme.BORDER), 1.5)
		NPTheme.text_centered(self, Vector2(r.position.x + 92.0, r.position.y + r.size.y / 2.0),
			String(labels[i]), 24, NPTheme.color(NPTheme.TEXT_DARK), 160.0)
		var pill: Rect2 = Rect2(r.position.x + r.size.x - 128.0, r.position.y + 8.0, 112.0, r.size.y - 16.0)
		var on: bool = bool(states[i])
		NPTheme.box(self, pill, 12.0,
			NPTheme.color(NPTheme.PRIMARY_BG if on else NPTheme.BTN_BG_OFF),
			NPTheme.color(NPTheme.BORDER), 1.5)
		NPTheme.text_centered(self, pill.position + pill.size / 2.0, "开" if on else "关", 22,
			NPTheme.color(NPTheme.PRIMARY_TEXT if on else NPTheme.TEXT_MUTED), pill.size.x)
	# 音量滑块：轨道 + 已填充 + 旋钮 + 百分比（关掉开关时保留数值，只用灰色提示）
	for i in range(2):
		var vkey: String = "set_vol_%d" % i
		if not _btns.has(vkey):
			continue
		var vr: Rect2 = _btns[vkey]["rect"]
		var bar: Rect2 = _vol_bar_rect(vr)
		var v: float = music_volume if i == 0 else sfx_volume
		var on: bool = music_on if i == 0 else sound_on
		NPTheme.box(self, bar, 5.0, NPTheme.color(NPTheme.BAR_BG), NPTheme.color(NPTheme.BAR_BORDER), 1.0)
		var fw: float = bar.size.x * clampf(v, 0.0, 1.0)
		if fw > 1.0:
			NPTheme.round_rect(self, Rect2(bar.position.x, bar.position.y, fw, bar.size.y), 5.0,
				NPTheme.color(NPTheme.BAR_FILL if on else NPTheme.TEXT_MUTED))
		var knob := Vector2(bar.position.x + fw, bar.position.y + bar.size.y / 2.0)
		draw_circle(knob, 11.0, NPTheme.color(NPTheme.PRIMARY_BG if on else NPTheme.BTN_BG_OFF))
		draw_arc(knob, 11.0, 0.0, TAU, 24, NPTheme.color(NPTheme.BORDER), 2.0)
		NPTheme.text_centered(self, Vector2(vr.position.x + 484.0, knob.y),
			"%d%%" % roundi(v * 100.0), 18,
			NPTheme.color(NPTheme.TEXT_DIM if on else NPTheme.TEXT_MUTED), 64.0)
	if not settings_from_title:
		_draw_button(_btns["set_restart"])
		_draw_button(_btns["set_exit"])


func _draw_progress(bar_y: float, label_y: float) -> void:
	var bw: float = float(_layout["bar_w"])
	var w: float = float(_layout["w"])
	var g_rect := Rect2(w / 2.0 - bw / 2.0, bar_y - 8.0, bw, 16.0)
	NPTheme.box(self, g_rect, 8.0, NPTheme.color(NPTheme.BAR_BG), NPTheme.color(NPTheme.BAR_BORDER), 1.0)
	var ratio_filled: float = float(_progress_filled) / float(maxi(_progress_total, 1))
	var ratio_linked: float = float(_progress_linked) / float(maxi(_progress_total, 1))
	ratio_filled = clampf(ratio_filled, 0.0, 1.0)
	ratio_linked = clampf(ratio_linked, 0.0, 1.0)
	if ratio_filled > 0.0:
		NPTheme.round_rect(self, Rect2(g_rect.position.x, bar_y - 5.0, bw * ratio_filled, 10.0),
			5.0, NPTheme.color(NPTheme.BAR_FILL, 120.0 / 255.0))
	if ratio_linked > 0.0:
		NPTheme.round_rect(self, Rect2(g_rect.position.x, bar_y - 5.0, bw * ratio_linked, 10.0),
			5.0, NPTheme.color(NPTheme.BAR_FILL))
	if ratio_linked > 0.0 and ratio_linked < ratio_filled:
		draw_rect(Rect2(g_rect.position.x + bw * ratio_linked - 1.0, bar_y - 5.0, 2.0, 10.0), NPTheme.color(NPTheme.BTN_BG))

	var head: String = "已填 %d/%d · 已连线 %d/%d" % [_progress_filled, _progress_total, _progress_linked, _progress_total]
	var parts: Array = []
	for seg in _segments:
		parts.append(str(seg[0]) if int(seg[0]) == int(seg[1]) else "%d-%d" % [int(seg[0]), int(seg[1])])
	var ranges: String = "  ".join(parts)
	var label_text: String = head
	if _segments.size() >= 2 and not ranges.is_empty():
		label_text = "%s · %s" % [head, ranges]
	# 100 格的连续段列表很长，必须按可用宽度截断，否则会溢出屏幕两侧
	label_text = NPTheme.fit_text(label_text, 18, bw - 12.0)
	NPTheme.text_centered(self, Vector2(w / 2.0, label_y), label_text, 18, NPTheme.color(NPTheme.TEXT_DARK), bw)


func _draw_meta_line(text: String, upper_y: float, lower_y: float) -> void:
	if text.is_empty():
		return
	var y: float = (upper_y + lower_y) / 2.0
	var cw: float = float(_layout["w"]) - 80.0
	if cw <= 0.0 or y < 0.0 or y > size.y:
		return
	NPTheme.box(self, Rect2(float(_layout["w"]) / 2.0 - cw / 2.0, y - 15.0, cw, 30.0), 10,
		NPTheme.color(NPTheme.PANEL, 230.0 / 255.0), NPTheme.color("#E8DCC2"), 1.0)
	NPTheme.text_centered(self, Vector2(float(_layout["w"]) / 2.0, y), text, 16, NPTheme.color(NPTheme.TEXT_DIM), cw - 24.0)


func _draw_button(info: Dictionary) -> void:
	var r: Rect2 = info["rect"]
	var primary: bool = bool(info["primary"])
	var enabled: bool = bool(info["enabled"])
	var fill: Color = NPTheme.color(NPTheme.PRIMARY_BG if primary else (NPTheme.BTN_BG if enabled else NPTheme.BTN_BG_OFF))
	var line: Color = NPTheme.color(NPTheme.BORDER)
	NPTheme.box(self, r, 12.0, fill, line, 2.0)
	var text_col: Color = NPTheme.color(NPTheme.PRIMARY_TEXT if primary else (NPTheme.BTN_TEXT if enabled else NPTheme.TEXT_MUTED))
	var fs: int = 20 if int(r.size.y) <= 44 else (24 if int(r.size.y) <= 72 else 26)
	NPTheme.text_centered(self, r.position + r.size / 2.0, String(info["text"]), fs, text_col, r.size.x)
