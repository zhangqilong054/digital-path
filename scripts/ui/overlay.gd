## 通用模态弹窗（纯表现层）
##
## 只回答「弹窗长什么样」：面板 + 标题 + 若干行文字 + 按钮的几何与文案。
## 不持有游戏状态、不做输入命中；谁显示、点哪个键回调什么，都由 HUD 决定。
## 三类弹窗（通关 / 失败 / 重开确认）共用同一份描述，新增弹窗只需加一个 kind。
##
## v2：标题改用字距而非全角空格；星级脉冲改为 lines[].scale（不换字号 → 基线不跳）；
## 重开确认的按钮主次反转——「取消」是金按钮，「确定重开」是次级红字（破坏性操作不抢权重）。

extends RefCounted

const NPTheme = preload("res://scripts/ui/theme.gd")

## 首关引导的三步文案。改这里必须对照 scripts/core/board.gd 的真实行为：
## 顺序连线（can_place 的 next 判定）、轻点擦除（Stroke.release → Board.erase）、
## 钥匙开锁（unlocked() = 集齐全部钥匙）。文案说错了比没有引导更糟。
const TUTORIAL_STEPS := [
	{
		"title": "按住拖动",
		"line": "按住数字，拖到相邻格",
		"detail": "按 1→2→3 的顺序连成一条路径",
	},
	{
		"title": "轻点擦除",
		"line": "轻点已填的数字可以擦掉",
		"detail": "擦掉后从那一格重新往下连",
	},
	{
		"title": "钥匙与锁",
		"line": "路径经过钥匙格就收下钥匙",
		"detail": "集齐全部钥匙，锁才会打开",
	},
]


## 生成弹窗描述。kind: "finish" / "fail" / "confirm" / "tutorial"
## finish: stars / star_pulse / seconds / linked / total / has_next
## confirm: message
## tutorial: step（1 起）
## 返回 { panel, title, title_size, title_y, lines, buttons }，未识别的 kind 返回空字典。
static func spec(kind: String, w: float, h: float, data: Dictionary) -> Dictionary:
	var cy: float = h / 2.0
	# 面板宽度自适应：窄屏（560 宽的小游戏容器）也整块落在视口内
	var pw: float = minf(620.0, w - 40.0)
	var step3: float = minf(186.0, (pw - 40.0 - 170.0) / 2.0)
	var bw3: float = minf(170.0, step3 - 16.0)
	var bw2: float = minf(220.0, (pw - 60.0) / 2.0)
	match kind:
		"finish":
			# 三星逐颗出现（§5.1）：单颗 0.16、间隔 0.06，最后一颗在 0.28s 收完
			var star_t: float = float(data.get("star_elapsed", 9.0))
			var has_next: bool = bool(data.get("has_next", true))
			# 结算停留多久由玩家决定：不再倒计时自动跳关，避免打断看结算与听音效
			var next_label: String = "下一关" if has_next else "再来一关"
			return {
				"panel": Rect2(w / 2.0 - pw / 2.0, cy - 220.0, pw, 440.0),
				"title": "通关", "title_size": 46, "title_tracking": 6.0, "title_y": cy - 160.0,
				"lines": [
					{"y": cy - 108.0, "text": NPTheme.star_text(int(data.get("stars", 0))),
						"size": 44, "color": NPTheme.STAR_GOLD,
						"stagger": 0.06, "stagger_dur": 0.16, "stagger_t": star_t},
					{"y": cy - 62.0,
						"text": "用时 %.1f 秒  ·  连线 %d/%d" % [
							float(data.get("seconds", 0.0)), int(data.get("linked", 0)), int(data.get("total", 0))],
						"size": 26, "color": NPTheme.BTN_TEXT},
					{"y": cy - 20.0, "text": "全部数字已连成一条路径",
						"size": 20, "color": NPTheme.TEXT_DIM},
				],
				"buttons": _row(cy + 130.0, bw3, 72.0, step3, [
					{"key": "f_replay", "label": "重玩本关"},
					{"key": "f_next", "label": next_label, "primary": true},
					{"key": "f_home", "label": "主菜单"},
				]),
			}
		"fail":
			return {
				"panel": Rect2(w / 2.0 - pw / 2.0, cy - 210.0, pw, 420.0),
				"title": "挑战失败", "title_size": 44, "title_color": NPTheme.DANGER_TEXT,
				"title_y": cy - 140.0, "divider_y": cy - 112.0,
				"lines": [
					{"y": cy - 64.0, "text": "%d 次错误已用完" % int(data.get("max_errors", 3)),
						"size": 26, "color": NPTheme.BTN_TEXT},
					{"y": cy - 20.0, "text": "数字必须连成一条路径", "size": 20, "color": NPTheme.TEXT_DIM},
				],
				"buttons": _row(cy + 110.0, bw2, 72.0, bw2 + 20.0, [
					{"key": "fail_retry", "label": "重试本关", "primary": true},
					{"key": "fail_home", "label": "主菜单"},
				]),
			}
		"confirm":
			var cw: float = minf(560.0, w - 40.0)
			var cbw: float = minf(220.0, (cw - 64.0) / 2.0)
			return {
				"panel": Rect2(w / 2.0 - cw / 2.0, cy - 160.0, cw, 320.0),
				"title": "重开本关？", "title_size": 34, "title_y": cy - 100.0,
				"lines": [
					{"y": cy - 30.0, "text": String(data.get("message", "")), "size": 22,
						"color": NPTheme.TEXT_DIM, "width": cw - 60.0},
				],
				# 取消是安全动作 → 金色主按钮；确定重开会清空已填 → 次级红字
				"buttons": _row(cy + 80.0, cbw, 72.0, cbw + 40.0, [
					{"key": "confirm_cancel", "label": "取消", "primary": true},
					{"key": "confirm_ok", "label": "确定重开", "danger": true},
				]),
			}
		"tutorial":
			# 三步引导：文案按真实规则写（顺序连线 / 点击擦除 / 钥匙开锁），
			# 每步只说一件事，详细规则留给顶区与 toast，避免首屏变说明书。
			var tw: float = minf(600.0, w - 40.0)
			var total: int = TUTORIAL_STEPS.size()
			var step: int = clampi(int(data.get("step", 1)), 1, total)
			var info: Dictionary = TUTORIAL_STEPS[step - 1]
			var last: bool = step >= total
			# 字号跟着面板宽度走：360 宽时面板只有 320，26 号字放不下 12 个字
			var wide: bool = tw >= 520.0
			var tbw: float = minf(220.0, (tw - 64.0) / 2.0)
			return {
				"panel": Rect2(w / 2.0 - tw / 2.0, cy - 180.0, tw, 360.0),
				"title": String(info["title"]), "title_size": 38 if wide else 30,
				"title_tracking": 4.0, "title_y": cy - 118.0,
				"lines": [
					{"y": cy - 74.0, "text": "第 %d / %d 步" % [step, total],
						"size": 20, "color": NPTheme.TEXT_MUTED},
					{"y": cy - 22.0, "text": String(info["line"]),
						"size": 26 if wide else 21, "color": NPTheme.BTN_TEXT},
					{"y": cy + 22.0, "text": String(info["detail"]),
						"size": 20 if wide else 17, "color": NPTheme.TEXT_DIM},
				],
				# 「跳过」永远是次级按钮：引导不该拦着玩家去玩
				"buttons": _row(cy + 110.0, tbw, 68.0, tbw + 40.0, [
					{"key": "tut_skip", "label": "跳过"},
					{"key": "tut_next", "label": "开始" if last else "下一步", "primary": true},
				]),
			}
	return {}


## 把描述画出来（按钮由调用方绘制，因为命中的 _btns 归 HUD 所有）
static func draw(ctrl: Control, s: Dictionary) -> void:
	if s.is_empty():
		return
	var panel: Rect2 = s["panel"]
	NPTheme.soft_shadow(ctrl, panel, 20.0, Vector2(0, 2), 2.0, 1.0)
	NPTheme.box(ctrl, panel, 20.0, NPTheme.color(NPTheme.BTN_BG), NPTheme.color(NPTheme.BORDER), 3.0)
	var cx: float = panel.position.x + panel.size.x / 2.0
	var title_col: Color = NPTheme.color(String(s.get("title_color", NPTheme.TEXT_DARK)))
	var title_size: int = int(s["title_size"])
	var tracking: float = float(s.get("title_tracking", 0.0))
	if tracking > 0.0:
		NPTheme.text_centered_tracked(ctrl, Vector2(cx, float(s["title_y"])), String(s["title"]),
			title_size, title_col, tracking, NPTheme.WEIGHT_BOLD)
	else:
		NPTheme.text_centered(ctrl, Vector2(cx, float(s["title_y"])), String(s["title"]),
			title_size, title_col, -1.0, NPTheme.WEIGHT_BOLD)
	if s.has("divider_y"):
		# 宽度跟面板走：太窄会读成标题下划线，不像分隔线
		var dy: float = float(s["divider_y"])
		var dw: float = maxf(160.0, panel.size.x - 140.0)
		NPTheme.round_rect(ctrl, Rect2(cx - dw / 2.0, dy, dw, 1.0), 0.5, NPTheme.color(NPTheme.CONFLICT_BG))
	for line in s["lines"]:
		var lc: Color = NPTheme.color(String(line["color"]))
		var ls: int = int(line["size"])
		var scale: float = float(line.get("scale", 1.0))
		if line.has("stagger"):
			# 三星：逐字缩放出现（不用「整串同一个 scale」，那读作一个图标在呼吸）
			_draw_staggered(ctrl, Vector2(cx, float(line["y"])), String(line["text"]), ls, lc,
				float(line["stagger_t"]), float(line["stagger"]), float(line["stagger_dur"]))
		elif not is_equal_approx(scale, 1.0):
			NPTheme.text_centered_scaled(ctrl, Vector2(cx, float(line["y"])), String(line["text"]),
				ls, lc, scale, NPTheme.WEIGHT_BOLD)
		else:
			NPTheme.text_centered(ctrl, Vector2(cx, float(line["y"])), String(line["text"]),
				ls, lc, float(line.get("width", -1.0)))


## ease-out-back：0→1 带约 10% 过冲，用于「出现」类缩放（不用于位移，避免回弹过头）
static func _ease_out_back(p: float) -> float:
	var s: float = 1.70158
	var q: float = clampf(p, 0.0, 1.0) - 1.0
	return 1.0 + (s + 1.0) * q * q * q + s * q * q


## 第 i 颗星在 t 秒时的缩放：起点 0.55（不是 0，避免从「无」里长出），带过冲收到 1.0
static func glyph_scale(t: float, i: int, stagger: float, dur: float) -> float:
	var p: float = clampf((t - float(i) * stagger) / maxf(0.01, dur), 0.0, 1.0)
	return 0.55 + 0.45 * _ease_out_back(p)


## 逐字绘制：每个字有自己的 transform，基线与字距都不变（整串宽度不变，不会左右晃）
static func _draw_staggered(
	ctrl: Control, center: Vector2, text: String, size: int, col: Color,
	t: float, stagger: float, dur: float,
) -> void:
	if text.is_empty():
		return
	var f: Font = NPTheme.font(NPTheme.WEIGHT_BOLD)
	var advances: Array = []
	var total: float = 0.0
	for i in range(text.length()):
		var aw: float = f.get_string_size(text[i], HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		advances.append(aw)
		total += aw
	var x: float = center.x - total / 2.0
	var baseline: float = float(size) * 0.35
	for i in range(text.length()):
		var gs: float = glyph_scale(t, i, stagger, dur)
		var cx: float = x + float(advances[i]) / 2.0
		var gc := col
		# 前 50% 时间内淡入，避免「小字突然出现」；缩放本身已经承担了「出现」的动感
		gc.a = col.a * clampf((t - float(i) * stagger) / maxf(0.01, dur * 0.5), 0.0, 1.0)
		ctrl.draw_set_transform(Vector2(cx, center.y), 0.0, Vector2(gs, gs))
		ctrl.draw_string(f, Vector2(-float(advances[i]) / 2.0, baseline), text[i],
			HORIZONTAL_ALIGNMENT_LEFT, -1, size, gc)
		ctrl.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		x += float(advances[i])


## 一排按钮：step 是相邻按钮中心的水平间距，返回 [left, ..., right] 顺序
static func _row(y: float, bw: float, bh: float, step: float, defs: Array) -> Array:
	var out: Array = []
	var n: int = defs.size()
	for i in range(n):
		var d: Dictionary = defs[i]
		out.append({
			"key": String(d["key"]),
			"label": String(d.get("label", "")),
			"dx": (float(i) - float(n - 1) / 2.0) * step,
			"y": y, "w": bw, "h": bh,
			"primary": bool(d.get("primary", false)),
			"danger": bool(d.get("danger", false)),
		})
	return out
