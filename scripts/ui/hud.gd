## 竖屏 HUD：标题页 / 顶部信息栏 / 底部操作栏 / 设置面板 / 提示气泡 / 通关、失败、重开确认弹窗。
## 由 GameController 统一转发指针事件（handle_pointer），避免全屏 Control 吃掉棋盘输入。
## 所有文字用 SystemFont 回退链，原生支持中文。

extends Control

const NPTheme = preload("res://scripts/ui/theme.gd")
const Rules = preload("res://scripts/core/rules.gd")

const TEX_HEART := "res://assets/textures/heart.png"
const LIFE_PULSE_DUR := 0.26
const LIFE_ERROR_DUR := 0.75

var _layout: Dictionary
var _cb: Dictionary = {}
var _show_sound: bool = true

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
var stars: int = 0
var undo_enabled: bool = true
var next_visible: bool = false

var toast_text: String = ""
var toast_left: float = 0.0

var finish_visible: bool = false
var finish_seconds: float = 0.0
var finish_linked: int = 0
var finish_total: int = 100
var finish_has_next: bool = true
var finish_left: int = 3
var finish_tick: float = 0.0
var _finish_next: Callable = Callable()
var _finish_replay: Callable = Callable()

var fail_visible: bool = false
var _fail_retry: Callable = Callable()

var confirm_visible: bool = false
var confirm_message: String = ""
var _confirm_ok: Callable = Callable()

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


func setup(l: Dictionary, callbacks: Dictionary, show_sound: bool = true) -> void:
	_layout = l
	_cb = callbacks
	_show_sound = show_sound
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if ResourceLoader.exists(TEX_HEART):
		_tex_heart = load(TEX_HEART)
	_rebuild_buttons()
	queue_redraw()


func blocks_board() -> bool:
	return finish_visible or fail_visible or confirm_visible or title_visible or settings_visible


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


func set_settings(music: bool, sfx: bool, vibration: bool) -> void:
	music_on = music
	sound_on = sfx
	vibration_on = vibration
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
	hide_finish()
	hide_fail()
	hide_confirm()
	settings_visible = false
	finish_visible = true
	finish_seconds = seconds
	finish_linked = linked
	finish_total = total
	finish_has_next = has_next
	_finish_next = on_next
	_finish_replay = on_replay
	if value >= 0:
		stars = clampi(value, 0, 3)
	finish_left = 3
	finish_tick = 0.0
	_rebuild_buttons()
	queue_redraw()


func hide_finish() -> void:
	finish_visible = false
	_finish_next = Callable()
	_finish_replay = Callable()
	_rebuild_buttons()
	queue_redraw()


func show_fail(on_retry: Callable) -> void:
	hide_finish()
	hide_confirm()
	settings_visible = false
	fail_visible = true
	_fail_retry = on_retry
	_rebuild_buttons()
	queue_redraw()


func hide_fail() -> void:
	fail_visible = false
	_fail_retry = Callable()
	_rebuild_buttons()
	queue_redraw()


func show_confirm(message: String, on_ok: Callable) -> void:
	hide_finish()
	hide_fail()
	settings_visible = false
	confirm_visible = true
	confirm_message = message
	_confirm_ok = on_ok
	_rebuild_buttons()
	queue_redraw()


func hide_confirm() -> void:
	confirm_visible = false
	_confirm_ok = Callable()
	_rebuild_buttons()
	queue_redraw()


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
	if finish_visible and finish_has_next:
		finish_tick += delta
		if finish_tick >= 1.0:
			finish_tick -= 1.0
			finish_left -= 1
			dirty = true
			_rebuild_buttons()
			if finish_left <= 0:
				var cb: Callable = _finish_next
				hide_finish()
				if cb.is_valid():
					cb.call()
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


## 设置面板的尺寸与行位：高度按「是否带功能键」收紧，避免底部留出大片空白
func _settings_metrics() -> Dictionary:
	var w: float = float(_layout["w"])
	var h: float = float(_layout["h"])
	var has_actions: bool = not settings_from_title
	var panel_h: float = 396.0 if has_actions else 306.0
	var top: float = roundf(h / 2.0 - panel_h / 2.0)
	return {
		"panel": Rect2(w / 2.0 - 310.0, top, 620.0, panel_h),
		"title_y": top + 50.0,
		"row0_y": top + 124.0,
		"row_step": 62.0,
		"actions_y": top + 344.0,
	}


func _add_settings_buttons() -> void:
	var w: float = float(_layout["w"])
	var m: Dictionary = _settings_metrics()
	for i in range(3):
		_btn("set_row_%d" % i, w / 2.0,
			float(m["row0_y"]) + float(i) * float(m["row_step"]), 520.0, 56.0, "")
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

	if finish_visible:
		var cy: float = h / 2.0 + 130.0
		_btn("f_replay", w / 2.0 - 186.0, cy, 170.0, 72.0, "重玩本关")
		_btn("f_next", w / 2.0, cy, 170.0, 72.0,
			"下一关 (%d)" % maxi(finish_left, 0) if finish_has_next else "再来一关")
		_btn("f_home", w / 2.0 + 186.0, cy, 170.0, 72.0, "主菜单")

	if fail_visible:
		var cy: float = h / 2.0 + 110.0
		_btn("fail_retry", w / 2.0 - 120.0, cy, 220.0, 72.0, "重试本关")
		_btn("fail_home", w / 2.0 + 120.0, cy, 220.0, 72.0, "主菜单")

	if confirm_visible:
		var cy: float = h / 2.0 + 80.0
		_btn("confirm_cancel", w / 2.0 - 130.0, cy, 220.0, 72.0, "取消")
		_btn("confirm_ok", w / 2.0 + 130.0, cy, 220.0, 72.0, "确定重开")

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


## 当前屏幕上可点的按钮：标题页 / 弹窗各自只认自己的前缀
func _allowed_buttons() -> Array:
	if title_visible:
		return _keys_with_prefix("title_")
	if finish_visible:
		return _keys_with_prefix("f_")
	if fail_visible:
		return _keys_with_prefix("fail_")
	if confirm_visible:
		return _keys_with_prefix("confirm_")
	return _btns.keys()


func _keys_with_prefix(prefix: String) -> Array:
	var out: Array = []
	for key in _btns.keys():
		if String(key).begins_with(prefix):
			out.append(key)
	return out


static func _is_modal_button(key: String) -> bool:
	return key.begins_with("f_") or key.begins_with("fail_") or key.begins_with("confirm_")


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
			var cb: Callable = _finish_next
			hide_finish()
			if cb.is_valid():
				cb.call()
		"f_replay":
			var cb: Callable = _finish_replay
			hide_finish()
			if cb.is_valid():
				cb.call()
		"f_home":
			hide_finish()
			_call("exit_level")
		"fail_retry":
			var cb: Callable = _fail_retry
			hide_fail()
			if cb.is_valid():
				cb.call()
		"fail_home":
			hide_fail()
			_call("exit_level")
		"confirm_cancel":
			hide_confirm()
		"confirm_ok":
			var cb: Callable = _confirm_ok
			hide_confirm()
			if cb.is_valid():
				cb.call()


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

	for btn_key in _btns.keys():
		var info: Dictionary = _btns[btn_key]
		if _is_modal_button(btn_key) or btn_key.begins_with("set_") or btn_key.begins_with("title_"):
			continue
		_draw_button(info)

	_draw_modal()
	if settings_visible:
		_draw_settings()


## 三类弹窗共用一套绘制：面板 + 标题 + 若干行文字 + 按钮键列表
func _draw_modal() -> void:
	var content: Dictionary = _modal_content()
	if content.is_empty():
		return
	_draw_overlay()
	var panel: Rect2 = content["panel"]
	_draw_panel(panel.position.x + panel.size.x / 2.0, panel.position.y + panel.size.y / 2.0,
		panel.size.x, panel.size.y)
	var cx: float = panel.position.x + panel.size.x / 2.0
	NPTheme.text_centered(self, Vector2(cx, float(content["title_y"])), String(content["title"]),
		int(content["title_size"]), NPTheme.color(NPTheme.TEXT_DARK))
	for line in content["lines"]:
		NPTheme.text_centered(self, Vector2(cx, float(line["y"])), String(line["text"]),
			int(line["size"]), NPTheme.color(String(line["color"])), float(line.get("width", -1.0)))
	for btn_key in content["buttons"]:
		_draw_button(_btns[btn_key])


func _modal_content() -> Dictionary:
	if not (finish_visible or fail_visible or confirm_visible):
		return {}
	var w: float = float(_layout["w"])
	var cy: float = float(_layout["h"]) / 2.0
	if finish_visible:
		var scale: float = 1.0
		if _star_pulse > 0.0:
			scale = 1.0 + 0.5 * sin((0.34 - _star_pulse) / 0.34 * PI)
		return {
			"panel": Rect2(w / 2.0 - 310.0, cy - 220.0, 620.0, 440.0),
			"title": "通 关", "title_size": 46, "title_y": cy - 160.0,
			"lines": [
				{"y": cy - 108.0, "text": NPTheme.star_text(stars),
					"size": int(round(34.0 * scale)), "color": NPTheme.STAR_GOLD},
				{"y": cy - 62.0, "text": "用时 %.1f 秒  ·  连线 %d/%d" % [finish_seconds, finish_linked, finish_total],
					"size": 26, "color": NPTheme.BTN_TEXT},
				{"y": cy - 20.0, "text": "全部数字已连成一条路径",
					"size": 20, "color": NPTheme.TEXT_DIM},
			],
			"buttons": ["f_replay", "f_next", "f_home"],
		}
	if fail_visible:
		return {
			"panel": Rect2(w / 2.0 - 310.0, cy - 210.0, 620.0, 420.0),
			"title": "挑战失败", "title_size": 44, "title_y": cy - 140.0,
			"lines": [
				{"y": cy - 64.0, "text": "3 次错误已用完", "size": 26, "color": NPTheme.BTN_TEXT},
				{"y": cy - 20.0, "text": "数字必须连成一条路径", "size": 20, "color": NPTheme.TEXT_DIM},
			],
			"buttons": ["fail_retry", "fail_home"],
		}
	return {
		"panel": Rect2(w / 2.0 - 280.0, cy - 160.0, 560.0, 320.0),
		"title": "重开本关？", "title_size": 34, "title_y": cy - 100.0,
		"lines": [
			{"y": cy - 30.0, "text": confirm_message, "size": 22,
				"color": NPTheme.TEXT_DIM, "width": 500.0},
		],
		"buttons": ["confirm_cancel", "confirm_ok"],
	}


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
