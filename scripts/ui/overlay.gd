## 通用模态弹窗（纯表现层）
##
## 只回答「弹窗长什么样」：面板 + 标题 + 若干行文字 + 按钮的几何与文案。
## 不持有游戏状态、不做输入命中；谁显示、点哪个键回调什么，都由 HUD 决定。
## 三类弹窗（通关 / 失败 / 重开确认）共用同一份描述，新增弹窗只需加一个 kind。

extends RefCounted

const NPTheme = preload("res://scripts/ui/theme.gd")


## 生成弹窗描述。kind: "finish" / "fail" / "confirm"
## finish: stars / star_pulse / seconds / linked / total / has_next / left
## confirm: message
## 返回 { panel, title, title_size, title_y, lines, buttons }，未识别的 kind 返回空字典。
static func spec(kind: String, w: float, h: float, data: Dictionary) -> Dictionary:
	var cy: float = h / 2.0
	match kind:
		"finish":
			var scale: float = 1.0
			var pulse: float = float(data.get("star_pulse", 0.0))
			if pulse > 0.0:
				scale = 1.0 + 0.5 * sin((0.34 - pulse) / 0.34 * PI)
			var has_next: bool = bool(data.get("has_next", true))
			var next_label: String = "下一关 (%d)" % maxi(int(data.get("left", 3)), 0) if has_next else "再来一关"
			return {
				"panel": Rect2(w / 2.0 - 310.0, cy - 220.0, 620.0, 440.0),
				"title": "通 关", "title_size": 46, "title_y": cy - 160.0,
				"lines": [
					{"y": cy - 108.0, "text": NPTheme.star_text(int(data.get("stars", 0))),
						"size": int(round(34.0 * scale)), "color": NPTheme.STAR_GOLD},
					{"y": cy - 62.0,
						"text": "用时 %.1f 秒  ·  连线 %d/%d" % [
							float(data.get("seconds", 0.0)), int(data.get("linked", 0)), int(data.get("total", 0))],
						"size": 26, "color": NPTheme.BTN_TEXT},
					{"y": cy - 20.0, "text": "全部数字已连成一条路径",
						"size": 20, "color": NPTheme.TEXT_DIM},
				],
				"buttons": _row(cy + 130.0, 170.0, 72.0, 186.0, [
					{"key": "f_replay", "label": "重玩本关"},
					{"key": "f_next", "label": next_label, "primary": true},
					{"key": "f_home", "label": "主菜单"},
				]),
			}
		"fail":
			return {
				"panel": Rect2(w / 2.0 - 310.0, cy - 210.0, 620.0, 420.0),
				"title": "挑战失败", "title_size": 44, "title_y": cy - 140.0,
				"lines": [
					{"y": cy - 64.0, "text": "%d 次错误已用完" % int(data.get("max_errors", 3)),
						"size": 26, "color": NPTheme.BTN_TEXT},
					{"y": cy - 20.0, "text": "数字必须连成一条路径", "size": 20, "color": NPTheme.TEXT_DIM},
				],
				"buttons": _row(cy + 110.0, 220.0, 72.0, 240.0, [
					{"key": "fail_retry", "label": "重试本关"},
					{"key": "fail_home", "label": "主菜单"},
				]),
			}
		"confirm":
			return {
				"panel": Rect2(w / 2.0 - 280.0, cy - 160.0, 560.0, 320.0),
				"title": "重开本关？", "title_size": 34, "title_y": cy - 100.0,
				"lines": [
					{"y": cy - 30.0, "text": String(data.get("message", "")), "size": 22,
						"color": NPTheme.TEXT_DIM, "width": 500.0},
				],
				"buttons": _row(cy + 80.0, 220.0, 72.0, 260.0, [
					{"key": "confirm_cancel", "label": "取消"},
					{"key": "confirm_ok", "label": "确定重开", "primary": true},
				]),
			}
	return {}


## 把描述画出来（按钮由调用方绘制，因为命中的 _btns 归 HUD 所有）
static func draw(ctrl: Control, s: Dictionary) -> void:
	if s.is_empty():
		return
	var panel: Rect2 = s["panel"]
	NPTheme.box(ctrl, panel, 24.0, NPTheme.color(NPTheme.BTN_BG), NPTheme.color(NPTheme.BORDER), 3.0)
	var cx: float = panel.position.x + panel.size.x / 2.0
	NPTheme.text_centered(ctrl, Vector2(cx, float(s["title_y"])), String(s["title"]),
		int(s["title_size"]), NPTheme.color(NPTheme.TEXT_DARK))
	for line in s["lines"]:
		NPTheme.text_centered(ctrl, Vector2(cx, float(line["y"])), String(line["text"]),
			int(line["size"]), NPTheme.color(String(line["color"])), float(line.get("width", -1.0)))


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
		})
	return out
