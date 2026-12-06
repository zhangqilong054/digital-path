## Headless 视觉回归：色板 / 对比度 / 触控矩形 / 布局不互压 / 弹窗边界 / 动效不泄漏 / 字号不越盘
## 运行：
##   Godot.console.exe --headless --path <项目> --script res://tools/tests/verify_visual.gd
##
## 这 8 类里有 3 类是 verify_core 完全没有覆盖的：
##   ① 绘制矩形 vs 命中矩形（触控契约）  ② WCAG 对比度  ③ 浮层/底板互压与弹窗边界

extends SceneTree

const NPTheme = preload("res://scripts/ui/theme.gd")
const Layout = preload("res://scripts/core/layout.gd")
const Overlay = preload("res://scripts/ui/overlay.gd")
const BoardView = preload("res://scripts/ui/board_view.gd")
const Grid = preload("res://scripts/core/grid.gd")
const Platform = preload("res://scripts/platform.gd")
const HUD = preload("res://scripts/ui/hud.gd")

## 窄屏组：360 是声明的最小支持宽度，390/720/900 覆盖常见手机与桌面
const NARROW_WIDTHS := [360.0, 390.0, 720.0, 900.0]

## 37 个语义色常量（少一个就说明色板被改名/删掉了）
const PALETTE := [
	"CANVAS", "PANEL", "PAPER", "TEXT_DARK", "TEXT_DIM", "TEXT_MUTED",
	"BORDER", "CELL", "CELL_BORDER", "CLUE_BG", "LINKED_BG", "CONFLICT_BG",
	"ERROR_BG", "HIGHLIGHT_BG", "CLUE_TEXT", "PLAYER_TEXT", "CONFLICT_TEXT", "LINE",
	"BTN_BG", "BTN_BG_OFF", "BTN_TEXT", "PRIMARY_BG", "PRIMARY_TEXT",
	"BAR_BG", "BAR_BORDER", "BAR_FILLED", "BAR_LINKED",
	"HEART_FULL", "HEART_EMPTY", "STAR_GOLD", "KEY_GOLD", "LOCK_GRAY",
	"HINT_ORANGE", "OVERLAY_DIM", "TOGGLE_OFF", "DANGER_TEXT", "DANGER_BORDER",
]

## 最小棋盘替身：只提供 board_view 取字号要用的 num_at / is_clue
class _StubBoard:
	var num_at: Array = []

	func is_clue(_c: int) -> bool:
		return false


var _failures: int = 0
var _checks: int = 0


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		push_error("[visual] 失败: %s" % msg)


func _initialize() -> void:
	print("[visual] 视觉回归开始")
	_verify_palette()
	_verify_contrast()
	_verify_geometry_pure()
	_verify_edge_links()
	_verify_narrow()
	_verify_branding()
	_verify_tutorial_layout()
	await _verify_scene()
	await _verify_tutorial()
	print("[visual] 共 %d 项断言，失败 %d 项" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


# ---------- ① 色板完整性 ----------

func _verify_palette() -> void:
	# GDScript 常量不在 Object.get() 的可见属性里，只能走脚本的常量表
	var theme_script = load("res://scripts/ui/theme.gd")
	var consts: Dictionary = theme_script.get_script_constant_map()
	for name in PALETTE:
		var ok: bool = consts.has(name)
		_check(ok, "色板缺少常量 %s" % name)
		if not ok:
			continue
		var hex: String = String(consts[name])
		_check(hex.begins_with("#") and (hex.length() == 7 or hex.length() == 9),
			"%s 不是合法 hex：%s" % [name, hex])
		_check(Color(hex).a > 0.0, "%s 不应是透明色" % name)


## sRGB 相对亮度（WCAG 2.x）
func _lum(hex: String) -> float:
	var c := Color(hex)
	var ch: Array = [c.r, c.g, c.b]
	var out: Array = []
	for v in ch:
		out.append(float(v) / 12.92 if float(v) <= 0.03928 else pow((float(v) + 0.055) / 1.055, 2.4))
	return 0.2126 * float(out[0]) + 0.7152 * float(out[1]) + 0.0722 * float(out[2])


## 去色后的灰度（0–255），用于「灰度可辨」验收：数字靠字重区分，但颜色也不能同灰
func _gray(hex: String) -> float:
	var c := Color(hex)
	return (0.299 * c.r + 0.587 * c.g + 0.114 * c.b) * 255.0


func _contrast(a: String, b: String) -> float:
	var la: float = _lum(a)
	var lb: float = _lum(b)
	var hi: float = maxf(la, lb)
	var lo: float = minf(la, lb)
	return (hi + 0.05) / (lo + 0.05)


# ---------- ② 对比度 ----------

func _verify_contrast() -> void:
	var c_player: float = _contrast(NPTheme.PLAYER_TEXT, NPTheme.LINKED_BG)
	_check(c_player >= 4.5, "玩家数字/浅蓝底 %.2f < 4.5" % c_player)
	var c_clue: float = _contrast(NPTheme.CLUE_TEXT, NPTheme.CLUE_BG)
	_check(c_clue >= 7.0, "线索数字/线索底 %.2f < 7" % c_clue)
	var c_dim: float = _contrast(NPTheme.TEXT_DIM, NPTheme.PANEL)
	_check(c_dim >= 4.5, "辅助文字/面板 %.2f < 4.5" % c_dim)
	var c_muted: float = _contrast(NPTheme.TEXT_MUTED, NPTheme.PANEL)
	_check(c_muted >= 3.0, "弱化文字/面板 %.2f < 3" % c_muted)
	var c_grid: float = _contrast(NPTheme.CELL_BORDER, NPTheme.CELL)
	_check(c_grid >= 1.4 and c_grid <= 2.2, "空格圆环/格子 %.2f 不在 [1.4,2.2]" % c_grid)
	var c_bars: float = _contrast(NPTheme.BAR_LINKED, NPTheme.BAR_FILLED)
	_check(c_bars >= 2.5, "两层进度条 %.2f < 2.5（分不出已填/已连线）" % c_bars)
	var c_track: float = _contrast(NPTheme.BAR_FILLED, NPTheme.BAR_BG)
	_check(c_track >= 1.35, "已填层与空轨道 %.2f < 1.35（看不出进度）" % c_track)
	var c_conf: float = _contrast(NPTheme.CONFLICT_TEXT, NPTheme.CONFLICT_BG)
	_check(c_conf >= 4.5, "冲突数字/软红底 %.2f < 4.5" % c_conf)
	var c_danger: float = _contrast(NPTheme.DANGER_TEXT, NPTheme.BTN_BG)
	_check(c_danger >= 4.5, "危险按钮红字/灰底 %.2f < 4.5" % c_danger)
	# 玩家数字与线索数字必须同亮度档分开，否则只能靠颜色区分状态
	_check(absf(_lum(NPTheme.PLAYER_TEXT) - _lum(NPTheme.CLUE_TEXT)) > 0.02,
		"玩家/线索数字亮度过于接近（灰度下不可辨）")


# ---------- ③/④/⑤ 纯几何断言 ----------

func _verify_geometry_pure() -> void:
	# 顶区只允许 3 条带：标题 / 状态 / 进度+说明
	var l: Dictionary = Layout.compute_hud_layout(720.0, 900.0, 10, 10)
	_check(int(l["header_bottom"]) <= 180, "顶区下界 %d > 180" % int(l["header_bottom"]))
	var bands: Array = []
	for key in ["top_y", "row2_y", "bar_y"]:
		var v: float = float(l[key])
		_check(not bands.has(v), "顶区出现重复条带 y=%d" % int(v))
		bands.append(v)
	_check(int(l["bar_y"]) == int(l["row2_y"]) + 40, "进度条与状态栏间距不是 40")

	# 棋盘底板外扩 10px：它不许压到进度说明，也不许压到底栏
	var plate := Rect2(720.0 / 2.0 - float(l["cell"]) * 5.0 - 10.0,
		float(l["board_top"]) - 10.0, float(l["cell"]) * 10.0 + 20.0,
		float(l["cell"]) * 10.0 + 20.0)
	_check(plate.position.y >= float(l["label_y"]) + 9.0,
		"棋盘底板压到进度说明：底板 %.1f，说明 %.1f" % [plate.position.y, float(l["label_y"]) + 9.0])
	_check(plate.end.y <= float(l["footer_top"]), "棋盘底板压到底栏")
	_check(plate.position.x >= 0.0 and plate.end.x <= 720.0, "棋盘底板越出内容区")

	# toast 浮层：三种分辨率下都不进棋盘
	for h in [800.0, 900.0, 1280.0, 2340.0]:
		var s: Dictionary = Layout.compute_hud_layout(720.0, h, 10, 10)
		var toast_bottom: float = float(s["toast_y"]) + float(s["toast_h"]) / 2.0
		_check(toast_bottom <= float(s["board_top"]) - 12.0,
			"toast 压到棋盘（h=%.0f）：%.1f vs %.1f" % [h, toast_bottom, float(s["board_top"])])

	# 标题页品牌块不与按钮打架
	for h in [800.0, 900.0, 1280.0, 2340.0]:
		var s2: Dictionary = Layout.compute_hud_layout(720.0, h, 10, 10)
		var brand_bottom: float = float(s2["brand_y"]) + float(s2["brand_h"])
		var btn_top: float = float(s2["title_btn_y"]) - 48.0
		_check(brand_bottom <= btn_top, "品牌图形压到主按钮（h=%.0f）" % h)
		_check(float(s2["title_sub_y"]) <= float(s2["brand_y"]), "副标题压到品牌图形（h=%.0f）" % h)
		_check(float(s2["title_btn2_y"]) + 32.0 <= h, "标题页次按钮出屏（h=%.0f）" % h)

	# 弹窗：560/720/1080 × 900/1280/2340 全部落在视口内，按钮不越界
	for w in [560.0, 720.0, 1080.0]:
		for h in [900.0, 1280.0, 2340.0]:
			for kind in ["finish", "fail", "confirm"]:
				var spec: Dictionary = Overlay.spec(kind, w, h,
					{"stars": 2, "star_pulse": 0.1, "seconds": 46.4, "linked": 100, "total": 100,
					"max_errors": 3, "message": "已填的数字会清空，线索保留", "has_next": true})
				_check(not spec.is_empty(), "弹窗 %s 无描述" % kind)
				if spec.is_empty():
					continue
				var panel: Rect2 = spec["panel"]
				_check(panel.position.x >= 0.0 and panel.end.x <= w
					and panel.position.y >= 0.0 and panel.end.y <= h,
					"%s 面板越界（%.0fx%.0f）：%s" % [kind, w, h, str(panel)])
				for b in spec["buttons"]:
					var bx: float = w / 2.0 + float(b["dx"]) - float(b["w"]) / 2.0
					var by: float = float(b["y"]) - float(b["h"]) / 2.0
					var br := Rect2(bx, by, float(b["w"]), float(b["h"]))
					_check(br.position.x >= 0.0 and br.end.x <= w and by >= 0.0 and br.end.y <= h,
						"%s 按钮 %s 越界（%.0fx%.0f）" % [kind, String(b["key"]), w, h])
					_check(panel.encloses(br), "%s 按钮 %s 不在面板内" % [kind, String(b["key"])])


## 从 edge_shape 的多边形量出「盘缘半宽」和「可见墨量（盘间面积）」。
## 盘缘半宽 = 曲线第一次穿过 x=r 时的横向半宽；墨量 = 对 x∈[r, span−r] 积分 2·h(x)。
func _band_metrics(view, a: Vector2, b: Vector2) -> Dictionary:
	var poly: PackedVector2Array = view.edge_shape(a, b)
	if poly.size() < 4:
		return {"rim_half": -1.0, "ink": -1.0}
	var d: Vector2 = b - a
	var span: float = d.length()
	var u: Vector2 = d / span
	var n: Vector2 = Vector2(-u.y, u.x)
	var r: float = view.disc_radius()
	var rim_half: float = -1.0
	for i in range(poly.size() - 1):
		var p0: Vector2 = poly[i]
		var p1: Vector2 = poly[i + 1]
		var x0: float = (p0 - a).dot(u)
		var x1: float = (p1 - a).dot(u)
		if absf(x1 - x0) < 1.0e-6:
			continue
		if (x0 - r) * (x1 - r) > 0.0:
			continue
		var t: float = clampf((r - x0) / (x1 - x0), 0.0, 1.0)
		var h0: float = absf((p0 - a).dot(n))
		var h1: float = absf((p1 - a).dot(n))
		rim_half = h0 + (h1 - h0) * t
		break
	var half_count: int = int(poly.size() / 2)
	var ink: float = 0.0
	for i in range(half_count - 1):
		var p0: Vector2 = poly[i]
		var p1: Vector2 = poly[i + 1]
		var x0: float = (p0 - a).dot(u)
		var x1: float = (p1 - a).dot(u)
		if absf(x1 - x0) < 1.0e-6:
			continue
		var lo: float = maxf(x0, r)
		var hi: float = minf(x1, span - r)
		if hi <= lo:
			continue
		var t0: float = (lo - x0) / (x1 - x0)
		var t1: float = (hi - x0) / (x1 - x0)
		var h0: float = absf((p0 - a).dot(n))
		var h1: float = absf((p1 - a).dot(n))
		var ha: float = h0 + (h1 - h0) * t0
		var hb: float = h0 + (h1 - h0) * t1
		ink += (ha + hb) * (hi - lo)
	return {"rim_half": rim_half, "ink": ink}


# ---------- ①-b 连接带几何：接缝必须藏在盘面 / 盘环内 ----------

## 旧版连线从格心拉到格心，被圆盘盖住后只剩「两头被切断的短柱」。
## 现在改画「腰宽固定 + 两端张开」的连接带，接缝落在盘内并被盘环盖住。
## 这一组断言固定六条要求，改参数时任何一条被破坏都会红：
##   1) 带子绝不允许逼近格子中心（否则又变回「从中心伸出的线段」）
##   2) 中段宽度等于 line_width()（带子不许被压细或被撑肥）
##   3) 带子最宽处仍明显窄于圆盘（否则读作「灌进格子」而不是「一条带」）
##   4) 收口角点必须落在「盘面 + 盘环」的覆盖范围内（否则接缝露出来）
##   5) 盘缘半宽正交/斜向一致（旧契约只锁中段，盘缘曾偷偷差 10%）
##   6) 斜向/正交可见墨量 ≤3.5（盘间隙物理上差 3.2×，超过说明宽度也失控）
## 转角不再补盘缘弧：实测那些弧会被读成额外连线，盘体本身负责衔接两端。
func _verify_edge_links() -> void:
	_check(BoardView.LINKED_RIM >= 1.5,
		"已连线盘环 %.1f < 1.5：带子被盘面切断的接缝会露出来" % BoardView.LINKED_RIM)
	# 带子与浅蓝盘面必须分得开（同一个蓝的深浅两层，不能糊成一片）
	var c_band: float = _contrast(NPTheme.LINE, NPTheme.LINKED_BG)
	_check(c_band >= 3.5, "连接带/浅蓝盘面 %.2f < 3.5（看不出带子在哪）" % c_band)

	for cell in [24, 43, 55, 64]:
		var view = BoardView.new()
		view.setup(Grid.build_grid(10, 10), cell)
		var r: float = view.disc_radius()
		var half: float = view.line_width() * 0.5
		_check(is_equal_approx(view.line_width(), maxf(4.0, roundf(float(cell) * 0.32))),
			"cell=%d 带宽 %.1f 与 LINE_NECK_RATIO 不符" % [cell, view.line_width()])
		# 收口角点到盘心的距离 ≤ 盘半径 + 半个环宽 → 被盘面或盘环盖住
		var chord: float = r * 0.88
		_check(sqrt(chord * chord + half * half) <= r + BoardView.LINKED_RIM * 0.5,
			"cell=%d 收口角点落在盘环之外：%.2f > %.2f" % [
				cell, sqrt(chord * chord + half * half), r + BoardView.LINKED_RIM * 0.5])
		var mid_halves: Dictionary = {}
		var rim_halves: Dictionary = {}
		var inks: Dictionary = {}
		for step in [Vector2(1, 0), Vector2(1, 1)]:
			var a: Vector2 = Vector2(200.0, 200.0)
			var b: Vector2 = a + step * float(cell)
			var poly: PackedVector2Array = view.edge_shape(a, b)
			_check(poly.size() >= 4, "cell=%d 相邻 %s 没生成连接带" % [cell, str(step)])
			if poly.size() < 4:
				continue
			var d: Vector2 = b - a
			var span: float = d.length()
			var u: Vector2 = d / span
			var n: Vector2 = Vector2(-u.y, u.x)
			var min_a: float = 1.0e9
			var min_b: float = 1.0e9
			var max_half: float = 0.0
			var mid_half: float = -1.0
			var mid_gap: float = 1.0e9
			for p in poly:
				min_a = minf(min_a, (p - a).length())
				min_b = minf(min_b, (p - b).length())
				max_half = maxf(max_half, absf((p - a).dot(n)))
				var gap: float = absf((p - a).dot(u) - span * 0.5)
				if gap < mid_gap:
					mid_gap = gap
					mid_half = absf((p - a).dot(n))
			mid_halves[step] = mid_half
			var m: Dictionary = _band_metrics(view, a, b)
			rim_halves[step] = float(m["rim_half"])
			inks[step] = float(m["ink"])
			# 1) 不逼近格心
			_check(min_a >= r * 0.85 and min_b >= r * 0.85,
				"cell=%d %s：带子逼近格心（%.1f / %.1f < %.1f），会变成「从中心伸出的线段」" % [
					cell, str(step), min_a, min_b, r * 0.85])
			# 2) 中段宽度
			_check(absf(mid_half - half) <= 1.0,
				"cell=%d %s：中段半宽 %.1f 与 line_width/2 = %.1f 不符" % [cell, str(step), mid_half, half])
			# 3) 最宽处仍明显窄于圆盘
			_check(max_half <= r * 0.75,
				"cell=%d %s：带子最宽 %.1f > 盘半径 75%%（%.1f），读作灌进格子" % [
					cell, str(step), max_half, r * 0.75])
		# 斜向与正交必须同宽，路径才不会忽粗忽细
		_check(absf(float(mid_halves[Vector2(1, 0)]) - float(mid_halves[Vector2(1, 1)])) <= 0.5,
			"cell=%d 正交/斜向带宽不一致：%.1f vs %.1f" % [
				cell, float(mid_halves[Vector2(1, 0)]), float(mid_halves[Vector2(1, 1)])])
		# 新增 5) 盘缘半宽必须也一致，不能只锁中段
		_check(absf(float(rim_halves[Vector2(1, 0)]) - float(rim_halves[Vector2(1, 1)])) <= 0.5,
			"cell=%d 盘缘半宽不一致：正交 %.2f / 斜向 %.2f" % [
				cell, float(rim_halves[Vector2(1, 0)]), float(rim_halves[Vector2(1, 1)])])
		# 新增 6) 墨量比有物理上限（盘间隙 12 vs 38.5px），超过说明宽度也失控
		var ink_ratio: float = float(inks[Vector2(1, 1)]) / maxf(1.0, float(inks[Vector2(1, 0)]))
		_check(ink_ratio <= 3.5,
			"cell=%d 斜向/正交可见墨量 %.2f > 3.5（盘间隙差 3.2×，超过说明宽度也失控）" % [cell, ink_ratio])
		view.free()


# ---------- ⑤ 窄屏降级（状态栏 / 滑块）----------

## 两个窄屏缺陷都是「按写死的下限排版」造成的，所以断言不看文案是否好看，
## 只看三条硬约束：状态栏不含省略号且必含钥匙数、状态栏不越界、滑块与百分比不重叠。
func _verify_narrow() -> void:
	# 最小支持尺寸自证：360×640 下 cell 不能低于 Layout.MIN_CELL、棋盘不越界
	# （这是「声明边界」而不是「假装达标」：10 列 44px 需要 488 宽，本玩法不可达）
	var ml: Dictionary = Layout.compute_hud_layout(Layout.MIN_W, Layout.MIN_H, 10, 10)
	_check(int(ml["cell"]) >= Layout.MIN_CELL,
		"最小支持宽度 %d 下 cell 只有 %d（下限 %d）" % [int(Layout.MIN_W), int(ml["cell"]), Layout.MIN_CELL])
	_check(float(ml["cell"]) * 10.0 + 48.0 <= Layout.MIN_W + 0.5,
		"最小支持宽度下棋盘越界：%.0f > %.0f" % [float(ml["cell"]) * 10.0 + 48.0, Layout.MIN_W])
	_check(float(ml["board_top"]) >= 0.0 and float(ml["board_bottom"]) <= Layout.MIN_H,
		"最小支持高度 %d 下棋盘越出屏幕：[%.0f, %.0f]"
			% [int(Layout.MIN_H), float(ml["board_top"]), float(ml["board_bottom"])])
	# 360×800 时高度不再是瓶颈，cell 必须回到宽度档 31
	var tall: Dictionary = Layout.compute_hud_layout(Layout.MIN_W, 800.0, 10, 10)
	_check(int(tall["cell"]) == 31,
		"360×800 下 cell 应回到宽度档 31，实际 %d" % int(tall["cell"]))
	for wv in NARROW_WIDTHS:
		var w: float = float(wv)
		var h: float = 800.0 if w < 500.0 else 900.0
		var l: Dictionary = Layout.compute_hud_layout(w, h, 10, 10)
		var hud = HUD.new()
		hud.setup(l, {})
		hud.show_game()
		hud.set_status_parts("★ 1:50", "钥匙 1/2", "锁未开", "按住数字拖动连线")
		var lw: float = float(l["w"])
		var meta_x: float = 20.0 + float(hud.lives_total) * 30.0 + 16.0
		var avail: float = maxf(0.0, lw - 140.0 - meta_x)
		var text: String = hud.status_text(avail)
		_check(not text.contains("…"), "%d 宽状态栏被省略号截断：%s" % [int(w), text])
		_check(text.contains("钥匙"), "%d 宽状态栏丢了钥匙数：%s" % [int(w), text])
		var tw: float = NPTheme.font().get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
		_check(tw <= avail + 0.5, "%d 宽状态栏超宽：%.1f > %.1f（%s）" % [int(w), tw, avail, text])
		_check(meta_x + tw <= lw - 140.0 + 0.5, "%d 宽状态栏越出右侧预留区" % int(w))

		hud.show_settings(false)
		var b0: Rect2 = hud._vol_bar_rect(hud._btns["set_vol_0"]["rect"])
		var b1: Rect2 = hud._vol_bar_rect(hud._btns["set_vol_1"]["rect"])
		_check(is_equal_approx(b0.size.x, b1.size.x),
			"%d 宽两条滑块轨道不等宽：%.1f / %.1f" % [int(w), b0.size.x, b1.size.x])
		for i in range(2):
			var rr: Rect2 = hud._btns["set_vol_%d" % i]["rect"]
			var bar: Rect2 = hud._vol_bar_rect(rr)
			var pct: Rect2 = hud._vol_pct_rect(rr)
			_check(bar.end.x + 4.0 <= pct.position.x,
				"%d 宽滑块 %d 轨道压住百分比：bar 右 %.1f / pct 左 %.1f"
					% [int(w), i, bar.end.x, pct.position.x])
			_check(pct.end.x <= rr.end.x + 0.5, "%d 宽百分比越出行右边界" % int(w))
			_check(bar.position.x >= rr.position.x and bar.size.x > 0.0,
				"%d 宽滑块 %d 轨道越出左边界" % [int(w), i])
		hud.free()


# ---------- ⑥/⑦/⑧ 需要真实场景 ----------

func _verify_scene() -> void:
	var scene = load("res://scenes/main.tscn")
	_check(scene != null, "主场景可加载")
	if scene == null:
		return
	var p = Platform.get_instance()
	var orig_music: bool = p.is_music_on()
	var orig_sound: bool = p.is_sound_on()
	p.set_music_on(false)
	var inst = scene.instantiate()
	# 本组只量几何：首关引导的模态会顶掉底栏按钮，先关掉（引导本身另有专门断言组）
	inst._skip_tutorial = true
	get_root().add_child(inst)
	await process_frame
	inst.show_title()
	var hud = inst._hud
	var layout: Dictionary = inst._layout
	var w: float = float(layout["w"])
	var h: float = float(layout["h"])

	# ⑦-a 绘制矩形 == 命中矩形（逐按钮），且都在视口内
	hud.show_game()
	for key in hud._btns.keys():
		var info: Dictionary = hud._btns[key]
		var rect: Rect2 = info["rect"]
		_check(hud._button_rect(info) == rect, "按钮 %s 绘制矩形与命中矩形不一致" % String(key))
		_check(rect.position.x >= 0.0 and rect.end.x <= w + 0.5
			and rect.position.y >= 0.0 and rect.end.y <= h + 0.5,
			"按钮 %s 越出内容区：%s" % [String(key), str(rect)])
		_check(rect.size.x > 0.0 and rect.size.y >= 32.0, "按钮 %s 命中区过小" % String(key))
	# 按下态只改绘制缩放，rect 必须一字不动
	var snapshot: Dictionary = {}
	for key in hud._btns.keys():
		snapshot[key] = hud._btns[key]["rect"]
	for key in ["undo", "hint", "settings"]:
		if hud._btns.has(key):
			hud._press_feedback(key)
	for key in snapshot.keys():
		_check(hud._btns[key]["rect"] == snapshot[key], "按下态改动了按钮 %s 的命中矩形" % String(key))

	# ⑥ 布局不互压：标题 / 计时 / 爱心 / 状态文字 / 进度 / 底板 / 底栏按钮
	var top_y: float = float(layout["top_y"])
	var row2_y: float = float(layout["row2_y"])
	var title_tw: float = minf(w - 200.0, NPTheme.font(NPTheme.WEIGHT_BOLD).get_string_size(
		hud.title, HORIZONTAL_ALIGNMENT_LEFT, -1, 34).x)
	var title_rect := Rect2(w / 2.0 - title_tw / 2.0, top_y - 20.0, title_tw, 40.0)
	var timer_tw: float = NPTheme.font().get_string_size(
		hud.timer_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 24).x
	var timer_rect := Rect2(w - 20.0 - timer_tw, top_y - 14.0, timer_tw, 28.0)
	var hearts_rect := Rect2(20.0, row2_y - 13.0, float(hud.lives_total) * 30.0, 26.0)
	var meta_x: float = 20.0 + float(hud.lives_total) * 30.0 + 16.0
	var meta_avail: float = maxf(0.0, w - 140.0 - meta_x)
	var meta_text: String = hud.status_text(meta_avail)
	var meta_tw: float = minf(meta_avail, NPTheme.font().get_string_size(
		meta_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x)
	var meta_rect := Rect2(meta_x, row2_y - 9.0, meta_tw, 18.0)
	var bar_rect := Rect2(w / 2.0 - float(layout["bar_w"]) / 2.0, float(layout["bar_y"]) - 8.0,
		float(layout["bar_w"]) - 60.0, 16.0)
	var label_rect := Rect2(bar_rect.position.x, float(layout["label_y"]) - 9.0, bar_rect.size.x, 18.0)
	var plate := Rect2(w / 2.0 - float(layout["cell"]) * 5.0 - 10.0,
		float(layout["board_top"]) - 10.0, float(layout["cell"]) * 10.0 + 20.0,
		float(layout["cell"]) * 10.0 + 20.0)
	var pairs: Array = [
		["标题", title_rect, "计时", timer_rect],
		["标题", title_rect, "设置按钮", hud._btns["settings"]["rect"]],
		["爱心", hearts_rect, "状态文字", meta_rect],
		["爱心", hearts_rect, "进度条", bar_rect],
		["状态文字", meta_rect, "进度条", bar_rect],
		["进度条", bar_rect, "进度说明", label_rect],
		["进度说明", label_rect, "棋盘底板", plate],
		["棋盘底板", plate, "底栏按钮", hud._btns["undo"]["rect"]],
		["棋盘底板", plate, "提示按钮", hud._btns["hint"]["rect"]],
	]
	for pr in pairs:
		var ra: Rect2 = pr[1]
		var rb: Rect2 = pr[3]
		_check(not ra.intersects(rb),
			"%s 与 %s 互压：%s / %s" % [String(pr[0]), String(pr[2]), str(ra), str(rb)])

	# ⑦-b 动效不泄漏：注入四类反馈，推进 1s 后必须清空
	var view = inst._view
	# 星级决定庆祝环数：1★ 单环 / 2★ 双环 / 3★ 三环（金蓝交替，时序不变）
	for pair in [[1, 1], [2, 2], [3, 3]]:
		view._fxs.clear()
		view.celebrate(int(pair[0]))
		var rings: int = 0
		for fx in view._fxs:
			if String(fx["kind"]) == "ring":
				rings += 1
		_check(rings == int(pair[1]),
			"%d★ 庆祝环应为 %d 个，实际 %d" % [int(pair[0]), int(pair[1]), rings])
	view._fxs.clear()
	view.celebrate()
	view.flash_edge(0, 1)
	view.pulse_cell(5, "place")
	view.pulse_cell(6, "error")
	view.pulse_cell(7, "key")
	view.unlock_fx(8)
	_check(not view._fxs.is_empty(), "注入动效后 _fxs 不应为空")
	var rects_before: Dictionary = {}
	for key in hud._btns.keys():
		rects_before[key] = hud._btns[key]["rect"]
	for i in range(40):
		view._process(0.05)
	_check(view._fxs.is_empty(), "动效 2s 后仍残留 %d 个（会持续重绘）" % view._fxs.size())
	_check(view._num_fades.is_empty(), "数字淡入未复位")
	_check(view._shake_t <= 0.0, "抖动状态未复位")
	_check(view._pop_t <= 0.0, "落子 pop 状态未复位")
	for key in rects_before.keys():
		_check(hud._btns[key]["rect"] == rects_before[key], "动效期间按钮 %s 的 rect 变了" % String(key))
	# 中断复位：dispose 语义由 reload 覆盖，这里断言新一局没有残留
	view.dispose()
	inst._rebuild_view()
	_check(inst._view._fxs.is_empty(), "重建棋盘后不应还带动效")

	# ⑦-c 落子 pop 与钥匙上浮（§5.1 / §4.5）
	var v2 = inst._view
	var cell_s: float = float(v2.cell_size)
	_check(is_equal_approx(v2.pop_scale(0), 1.0), "没有落子的格子不应有 pop")
	v2.pulse_cell(5, "place")
	v2._process(0.07)
	var pk: float = v2.pop_scale(5)
	_check(pk > 1.05 and pk <= 1.0 + 0.12 + 0.001, "落子 pop 峰值应在 1.05–1.12，实际 %.3f" % pk)
	_check(is_equal_approx(v2.pop_scale(6), 1.0), "pop 只应作用于刚落的那一格")
	_check(v2.disc_radius() * (1.0 + 0.12) <= cell_s * 0.5,
		"pop 放大后圆盘越出格子（%.1f > %.1f）" % [v2.disc_radius() * 1.12, cell_s * 0.5])
	v2._process(0.3)
	_check(is_equal_approx(v2.pop_scale(5), 1.0) and v2._pop_cell == -1, "pop 应在 0.14s 内归位")
	_check(v2._fxs.is_empty(), "落子涟漪应在 0.18s 内清空")
	# 钥匙拾取：数据层会立刻移除本体，必须补一个「上浮 4px + 淡出」的替身
	v2.pulse_cell(7, "key")
	var kfx: Dictionary = {}
	for fx in v2._fxs:
		if String(fx["kind"]) == "key":
			kfx = fx
	_check(not kfx.is_empty(), "拾取钥匙没有上浮动效")
	if not kfx.is_empty():
		_check(is_equal_approx(float(kfx["rise"]), 4.0),
			"钥匙上浮应为 4px，实际 %.1f" % float(kfx["rise"]))
		_check(absf(float(kfx["side"]) - roundf(cell_s * 0.44)) < 0.01,
			"钥匙替身尺寸应为 0.44 格（%.1f）" % float(kfx["side"]))
	v2._process(0.4)
	_check(v2._fxs.is_empty(), "钥匙上浮应在 0.28s 内清空")

	# ⑧ 字号：整盘一档 + 不越盘
	# 8a 实测字宽不越盘：s ∈ {28,46,55,64} × 盘上最长标签 ∈ {"9","97","199"}
	var bold: Font = NPTheme.font(NPTheme.WEIGHT_BOLD)
	for s in [28.0, 46.0, 55.0, 64.0]:
		var limit: float = (s - 12.0) * 0.92
		for widest in ["9", "97", "199"]:
			var fs: int = BoardView.num_font_size(s, widest)
			var tw: float = bold.get_string_size(widest, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			_check(tw <= limit, "s=%.0f「%s」：字宽 %.1f 超盘径上限 %.1f" % [s, widest, tw, limit])
			_check(fs >= 7, "s=%.0f「%s」：字号 %d 过小" % [s, widest, fs])
		# 8b 位数越多字号只降不升（全盘定档的单调性，保证短标签不会被长标签撑大）
		_check(BoardView.num_font_size(s, "9") >= BoardView.num_font_size(s, "97")
			and BoardView.num_font_size(s, "97") >= BoardView.num_font_size(s, "199"),
			"s=%.0f：字号对位数不单调" % s)
	# 8b-2 只要有富余就不该缩：s ≥ 46 时两位数必须保持 0.46s
	for s2 in [46.0, 55.0, 64.0]:
		_check(BoardView.num_font_size(s2, "97") == int(round(s2 * 0.46)),
			"s=%.0f：两位数被无谓缩小（%d < %.0f）" % [s2, BoardView.num_font_size(s2, "97"), s2 * 0.46])
	# 8c 同一块棋盘只有一个字号：2 位与 3 位混排时，全盘取最长标签那一档
	var stub := _StubBoard.new()
	stub.num_at.resize(100)
	for i in range(100):
		stub.num_at[i] = 0
	stub.num_at[0] = 7
	stub.num_at[1] = 97
	stub.num_at[2] = 199
	var probe = BoardView.new()
	probe.setup(Grid.build_grid(10, 10), 55)
	probe._board = stub
	var fs_board: int = probe.board_num_font()
	_check(fs_board == BoardView.num_font_size(55.0, "199"),
		"混排棋盘未按最长标签定档：%d ≠ %d" % [fs_board, BoardView.num_font_size(55.0, "199")])
	_check(fs_board < BoardView.num_font_size(55.0, "97"),
		"三位数没有为宽度让位（%d 与两位数同大，会贴盘边）" % fs_board)
	# 缓存不能跨尺寸串档：同一实例换格子边长必须重算
	probe.cell_size = 64
	_check(probe.board_num_font() == BoardView.num_font_size(64.0, "199"),
		"换格子边长后仍用旧字号（缓存键漏了 cell_size）")
	probe.free()

	# ⑨ 灰度可辨（§4.3 的验收方法）：线索/玩家数字去掉颜色后不能同灰，否则只剩颜色在区分
	var g_clue: float = _gray(NPTheme.CLUE_TEXT)
	var g_player: float = _gray(NPTheme.PLAYER_TEXT)
	_check(absf(g_clue - g_player) >= 12.0,
		"灰度后线索/玩家数字仅差 %.1f（< 12），字重差异会被颜色依赖掩盖" % absf(g_clue - g_player))

	# ⑩ 三星逐颗出现（§3.5 / §5.1）：单颗 0.16、间隔 0.06，整串不得共用一个 scale
	var fin: Dictionary = Overlay.spec("finish", 720.0, 900.0, {"stars": 3, "star_elapsed": 0.0})
	var star_line: Dictionary = fin["lines"][0]
	_check(star_line.has("stagger") and star_line.has("stagger_t"), "星级行缺少逐颗出现参数")
	_check(is_equal_approx(float(star_line.get("stagger", 0.0)), 0.06), "星级间隔应为 0.06s")
	_check(not star_line.has("scale"), "星级不应再用「整串 scale」（那是一个图标在呼吸）")
	var g0: float = Overlay.glyph_scale(0.05, 0, 0.06, 0.16)
	var g2: float = Overlay.glyph_scale(0.05, 2, 0.06, 0.16)
	_check(g0 > g2 + 0.1, "t=0.05 时第一颗应明显大于第三颗（%.2f vs %.2f）" % [g0, g2])
	_check(is_equal_approx(Overlay.glyph_scale(1.0, 0, 0.06, 0.16), 1.0)
		and is_equal_approx(Overlay.glyph_scale(1.0, 2, 0.06, 0.16), 1.0),
		"动效结束后三星必须回到 scale 1.0（否则结算弹窗一直偏大）")
	_check(g0 <= 1.06, "出现动画过冲不得超过 6%%（实际峰值 %.2f）" % g0)

	# 恢复用户设置
	p.set_music_on(orig_music)
	p.set_sound_on(orig_sound)
	inst._audio.shutdown()
	inst.queue_free()
	await process_frame


# ---------- ⑨ 品牌资产（图标 / 启动画面） ----------

## 启动画面底色必须等于 CANVAS：不一致就会在进第一帧前闪一下别的颜色。
## 图标与启动图形本身靠 docs/screenshots/icon-sizes.png 人眼确认，这里只守住「文件在、格式对」。
func _verify_branding() -> void:
	var bg: Color = ProjectSettings.get_setting("application/boot_splash/bg_color", Color.BLACK)
	var canvas: Color = NPTheme.color(NPTheme.CANVAS)
	_check(is_equal_approx(bg.r, canvas.r) and is_equal_approx(bg.g, canvas.g)
		and is_equal_approx(bg.b, canvas.b),
		"启动画面底色 %s 与 CANVAS %s 不一致（进第一帧前会闪）"
			% [bg.to_html(false), canvas.to_html(false)])
	var splash: String = String(ProjectSettings.get_setting("application/boot_splash/image", ""))
	_check(not splash.is_empty() and ResourceLoader.exists(splash),
		"启动画面图片不存在：%s" % splash)
	_check(splash.get_extension().to_lower() == "png",
		"启动画面必须是 PNG（引擎拒绝 SVG），当前 %s" % splash)
	var icon: String = String(ProjectSettings.get_setting("application/config/icon", ""))
	_check(not icon.is_empty() and ResourceLoader.exists(icon), "应用图标不存在：%s" % icon)


# ---------- ⑩ 引导文案不溢出 ----------

## 引导是纯静态文案，最容易出的问题就是窄屏下文字比面板宽 —— 顶区截断那类 bug 的翻版。
## 这里对四档宽度、三步文案逐一量字宽，并顺带守住面板/按钮不越界。
func _verify_tutorial_layout() -> void:
	var steps: int = Overlay.TUTORIAL_STEPS.size()
	_check(steps == 3, "引导应为 3 步，实际 %d 步" % steps)
	for wv in NARROW_WIDTHS:
		var h: float = 800.0 if wv < 500.0 else 900.0
		for step in range(1, steps + 1):
			var spec: Dictionary = Overlay.spec("tutorial", wv, h, {"step": step})
			_check(not spec.is_empty(), "%.0f 宽第 %d 步没有生成弹窗描述" % [wv, step])
			if spec.is_empty():
				continue
			var panel: Rect2 = spec["panel"]
			_check(panel.position.x >= 0.0 and panel.end.x <= wv + 0.5,
				"%.0f 宽第 %d 步面板横向越界：[%.0f, %.0f]"
					% [wv, step, panel.position.x, panel.end.x])
			_check(panel.position.y >= 0.0 and panel.end.y <= h + 0.5,
				"%.0f 宽第 %d 步面板纵向越界：[%.0f, %.0f]"
					% [wv, step, panel.position.y, panel.end.y])
			for line in spec["lines"]:
				var tw: float = NPTheme.font().get_string_size(String(line["text"]),
					HORIZONTAL_ALIGNMENT_LEFT, -1, int(line["size"])).x
				_check(tw <= panel.size.x - 40.0,
					"%.0f 宽第 %d 步文案超宽：%d 号字「%s」占 %.0f > %.0f"
						% [wv, step, int(line["size"]), String(line["text"]), tw, panel.size.x - 40.0])
			for b in spec["buttons"]:
				var bx: float = panel.position.x + panel.size.x / 2.0 + float(b["dx"])
				_check(bx - float(b["w"]) / 2.0 >= panel.position.x - 0.5
					and bx + float(b["w"]) / 2.0 <= panel.end.x + 0.5,
					"%.0f 宽第 %d 步按钮 %s 超出面板" % [wv, step, String(b["key"])])
	var last: Dictionary = Overlay.spec("tutorial", 720.0, 900.0, {"step": steps})
	_check(String(last["buttons"][1]["label"]) == "开始",
		"最后一步的按钮文案应为「开始」，实际 %s" % String(last["buttons"][1]["label"]))


# ---------- ⑪ 首关引导的触发与一次性 ----------

## 引导是「跨局状态 + 模态」，只有真场景能验：弹出 → 翻页 → 收尾 → 不再弹。
func _verify_tutorial() -> void:
	var p = Platform.get_instance()
	var orig: bool = p.is_tutorial_seen()
	p.set_tutorial_seen(false)

	var scene = load("res://scenes/main.tscn")
	var inst = scene.instantiate()
	get_root().add_child(inst)
	await process_frame
	inst.start_level(0)
	await process_frame
	var hud = inst._hud
	_check(hud.has_modal(), "首关第一次进入应弹出引导")
	_check(hud._modal == "tutorial", "弹窗类型应为 tutorial，实际 %s" % hud._modal)
	_check(String(hud._modal_spec().get("title", "")) == String(Overlay.TUTORIAL_STEPS[0]["title"]),
		"第 1 步标题不符：%s" % String(hud._modal_spec().get("title", "")))

	# 引导期间点棋盘不应启动笔画：守的是 hud.handle_pointer 末尾那句
	# 「弹窗遮罩本身也吞掉点击」——把它删掉，点击就会穿透到棋盘。
	# 只查 filled 抓不到：线索格本来就落不了子，必须看笔画状态本身。
	var before: int = int(inst._board.filled())
	var xf: Transform2D = inst._view.get_global_transform_with_canvas()
	inst._pointer(xf * inst._view.cell_center(0), true)
	_check(not inst._stroke.active, "引导打开时按下棋盘启动了笔画（模态没挡住输入）")
	inst._pointer(xf * inst._view.cell_center(0), false)
	await process_frame
	_check(int(inst._board.filled()) == before,
		"引导打开时点棋盘改了局面：%d → %d" % [before, int(inst._board.filled())])

	hud._on_button("tut_next")
	await process_frame
	_check(String(hud._modal_spec().get("title", "")) == String(Overlay.TUTORIAL_STEPS[1]["title"]),
		"第 2 步标题不符")
	hud._on_button("tut_next")
	await process_frame
	var s3: Dictionary = hud._modal_spec()
	_check(String(s3.get("title", "")) == String(Overlay.TUTORIAL_STEPS[2]["title"]), "第 3 步标题不符")
	_check(String(s3["buttons"][1]["label"]) == "开始", "最后一步按钮应为「开始」")

	hud._on_button("tut_next")
	await process_frame
	_check(not hud.has_modal(), "走完三步后弹窗应关闭")
	_check(p.is_tutorial_seen(), "看完引导应写入「已看过」标记")

	inst.start_level(0)
	await process_frame
	_check(not hud.has_modal(), "第二次进入首关不应再弹引导")

	# 跳过路径：清标记重进，点「跳过」也要落标记
	p.set_tutorial_seen(false)
	inst.start_level(0)
	await process_frame
	_check(hud.has_modal(), "清掉标记后应重新弹出引导")
	hud._on_button("tut_skip")
	await process_frame
	_check(not hud.has_modal() and p.is_tutorial_seen(), "「跳过」应关闭引导并落标记")

	p.set_tutorial_seen(orig)
	inst._audio.shutdown()
	inst.queue_free()
	await process_frame
