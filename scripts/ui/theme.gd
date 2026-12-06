## 暖纸桌游视觉规范（从 number-path/docs/ui-warm-spec.md 移植）
## 集中色板、字体与绘制辅助，避免各控件各写一套。
##
## 色彩语义（v2，改动只涉及 6 个常量）：
##   蓝 = 玩家路径（数字 / 连线 / 进度条已连线层），全场只有一个蓝；
##   金 = 线索与主操作（线索底 / 主按钮 / 钥匙 / 星级）；
##   红 = 刚发生的问题（错误 / 冲突），且仅此一处；
##   辅助信息一律 TEXT_DIM 以下，不与棋盘数字同亮度。

extends RefCounted

const CANVAS := "#F5EFE2"
const PANEL := "#FBF6EA"
const PAPER := "#FFFDF7"
const TEXT_DARK := "#3A3226"
const TEXT_DIM := "#7A6D57"
const TEXT_MUTED := "#8A7B60"
const BORDER := "#D8CCB2"
const CELL := "#FAF6EC"
const CELL_BORDER := "#CDBE9F"
const CLUE_BG := "#F0E4C8"
const LINKED_BG := "#CFE3FF"
const CONFLICT_BG := "#F7C6C6"
const ERROR_BG := "#E74C3C"
const HIGHLIGHT_BG := "#FFF3B8"
const CLUE_TEXT := "#4A3F2A"
const PLAYER_TEXT := "#1758C8"
const CONFLICT_TEXT := "#9C3226"
const LINE := "#1758C8"
const BTN_BG := "#FFF9EC"
const BTN_BG_OFF := "#EFE8DA"
const BTN_TEXT := "#4A3F2A"
const PRIMARY_BG := "#C9973C"
const PRIMARY_TEXT := "#2E271C"
const BAR_BG := "#E3D9C4"
const BAR_BORDER := "#B4A47F"
const BAR_FILLED := "#C6B084"
const BAR_LINKED := "#1758C8"
const TOGGLE_OFF := "#CFC6B4"
const DANGER_TEXT := "#9C3226"
const DANGER_BORDER := "#D9A9A2"
const HEART_FULL := "#D6443A"
const HEART_EMPTY := "#B8B0A2"
const STAR_GOLD := "#B8862F"
const KEY_GOLD := "#E6B33C"
const LOCK_GRAY := "#8C8378"
const HINT_ORANGE := "#FF8C1A"
const OVERLAY_DIM := "#1C1710"

## 字重只有两档：正文 400 / 强调 700。不引入字体文件，靠 SystemFont 的 weight 属性。
const WEIGHT_BODY := 400
const WEIGHT_BOLD := 700

static var _fonts: Dictionary = {}


static func color(hex: String, alpha: float = 1.0) -> Color:
	var c := Color(hex)
	c.a = alpha
	return c


## 中文字体：SystemFont 按名称回退，覆盖 Windows 微软雅黑 / Linux / macOS 常见字体。
## 按字重缓存两份实例——「线索 vs 玩家」靠字重区分，不必只依赖颜色。
static func font(weight: int = WEIGHT_BODY) -> Font:
	var key: int = WEIGHT_BOLD if weight >= 600 else WEIGHT_BODY
	if _fonts.has(key):
		return _fonts[key]
	var f := SystemFont.new()
	f.font_names = PackedStringArray([
		"Microsoft YaHei", "微软雅黑", "Noto Sans CJK SC", "Source Han Sans SC",
		"PingFang SC", "SimHei", "WenQuanYi Micro Hei", "sans-serif",
	])
	f.font_weight = key
	_fonts[key] = f
	return f


## Godot 没有内置圆角矩形绘制，用两个矩形 + 四个圆拼出同样效果。
static func round_rect(ctrl: Control, rect: Rect2, radius: float, fill: Color) -> void:
	var r: float = minf(radius, minf(rect.size.x, rect.size.y) / 2.0)
	ctrl.draw_rect(Rect2(rect.position.x + r, rect.position.y, rect.size.x - 2.0 * r, rect.size.y), fill)
	ctrl.draw_rect(Rect2(rect.position.x, rect.position.y + r, rect.size.x, rect.size.y - 2.0 * r), fill)
	ctrl.draw_circle(rect.position + Vector2(r, r), r, fill)
	ctrl.draw_circle(rect.position + Vector2(rect.size.x - r, r), r, fill)
	ctrl.draw_circle(rect.position + Vector2(r, rect.size.y - r), r, fill)
	ctrl.draw_circle(rect.position + Vector2(rect.size.x - r, rect.size.y - r), r, fill)


static func round_rect_outline(ctrl: Control, rect: Rect2, radius: float, line: Color, width: float) -> void:
	var r: float = minf(radius, minf(rect.size.x, rect.size.y) / 2.0)
	var left: float = rect.position.x
	var top: float = rect.position.y
	var right: float = rect.position.x + rect.size.x
	var bottom: float = rect.position.y + rect.size.y
	ctrl.draw_line(Vector2(left + r, top), Vector2(right - r, top), line, width)
	ctrl.draw_line(Vector2(left + r, bottom), Vector2(right - r, bottom), line, width)
	ctrl.draw_line(Vector2(left, top + r), Vector2(left, bottom - r), line, width)
	ctrl.draw_line(Vector2(right, top + r), Vector2(right, bottom - r), line, width)
	ctrl.draw_arc(Vector2(left + r, top + r), r, PI, 1.5 * PI, 10, line, width)
	ctrl.draw_arc(Vector2(right - r, top + r), r, 1.5 * PI, 2.0 * PI, 10, line, width)
	ctrl.draw_arc(Vector2(right - r, bottom - r), r, 0.0, 0.5 * PI, 10, line, width)
	ctrl.draw_arc(Vector2(left + r, bottom - r), r, 0.5 * PI, PI, 10, line, width)


static func box(ctrl: Control, rect: Rect2, radius: float, fill: Color, line: Color, width: float) -> void:
	round_rect(ctrl, rect, radius, fill)
	if width > 0.0:
		round_rect_outline(ctrl, rect, radius, line, width)


## 软阴影：自绘没有 blur，用 3 层同心圆角矩形叠出扩散感（总强度约 8%）。
## 由外到内画，外层最淡；静止时只画一次，不进 _process。
static func soft_shadow(
	ctrl: Control, rect: Rect2, radius: float, offset: Vector2, spread: float, strength: float,
) -> void:
	var alphas: Array = [0.02, 0.03, 0.03]
	for i in range(3):
		var grow: float = spread * float(2 - i)
		var r: Rect2 = Rect2(
			rect.position + offset - Vector2(grow, grow),
			rect.size + Vector2(grow, grow) * 2.0
		)
		round_rect(ctrl, r, radius + grow, color(OVERLAY_DIM, float(alphas[i]) * strength))


## 水平/垂直都居中的文字。draw_string 的 y 是基线，故加 0.35em 修正。
static func text_centered(
	ctrl: Control, center: Vector2, text: String, size: int, col: Color, width: float = -1.0,
	weight: int = WEIGHT_BODY,
) -> void:
	text_aligned(ctrl, center, text, size, col, HORIZONTAL_ALIGNMENT_CENTER, width, weight)


## 左对齐：x 是文字左边缘，y 是垂直中心。
static func text_left(
	ctrl: Control, left: float, center_y: float, text: String, size: int, col: Color,
	width: float = -1.0, weight: int = WEIGHT_BODY,
) -> void:
	text_aligned(ctrl, Vector2(left, center_y), text, size, col, HORIZONTAL_ALIGNMENT_LEFT, width, weight)


## 右对齐：x 是文字右边缘。计时/百分比用它可以避免位数变化时左右跳动。
static func text_right(
	ctrl: Control, right: float, center_y: float, text: String, size: int, col: Color,
	width: float = -1.0, weight: int = WEIGHT_BODY,
) -> void:
	text_aligned(ctrl, Vector2(right, center_y), text, size, col, HORIZONTAL_ALIGNMENT_RIGHT, width, weight)


## anchor 的语义随 align 变化：CENTER 是中心、LEFT 是左边缘、RIGHT 是右边缘。
static func text_aligned(
	ctrl: Control, anchor: Vector2, text: String, size: int, col: Color,
	align: int, width: float = -1.0, weight: int = WEIGHT_BODY,
) -> void:
	if text.is_empty():
		return
	var f: Font = font(weight)
	var tw: float = f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var box_w: float = maxf(width, tw + 2.0)
	var pos_x: float = anchor.x
	if align == HORIZONTAL_ALIGNMENT_CENTER:
		pos_x = anchor.x - box_w / 2.0
	elif align == HORIZONTAL_ALIGNMENT_RIGHT:
		pos_x = anchor.x - box_w
	ctrl.draw_string(f, Vector2(pos_x, anchor.y + float(size) * 0.35), text, align, box_w, size, col)


## 字距：逐字绘制（标题 ≤ 6 字，成本可忽略）。停止在文案里手写全角空格。
static func tracking(text: String, spacing: float) -> float:
	if text.length() <= 1:
		return 0.0
	return spacing * float(text.length() - 1)


static func text_centered_tracked(
	ctrl: Control, center: Vector2, text: String, size: int, col: Color, spacing: float,
	weight: int = WEIGHT_BOLD,
) -> void:
	if text.is_empty():
		return
	var f: Font = font(weight)
	var advances: Array = []
	var total: float = 0.0
	for i in range(text.length()):
		var ch: String = text[i]
		var aw: float = f.get_string_size(ch, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		advances.append(aw)
		total += aw
	total += tracking(text, spacing)
	var x: float = center.x - total / 2.0
	var baseline: float = center.y + float(size) * 0.35
	for i in range(text.length()):
		ctrl.draw_string(f, Vector2(x, baseline), text[i], HORIZONTAL_ALIGNMENT_LEFT, -1, size, col)
		x += float(advances[i]) + spacing


## 用 transform 缩放文字：字号不变 → 基线不跳动（星级脉冲用这个，不用改 size）。
static func text_centered_scaled(
	ctrl: Control, center: Vector2, text: String, size: int, col: Color, scale: float,
	weight: int = WEIGHT_BODY,
) -> void:
	if text.is_empty():
		return
	var k: float = clampf(scale, 0.2, 3.0)
	ctrl.draw_set_transform(center, 0.0, Vector2(k, k))
	text_centered(ctrl, Vector2.ZERO, text, size, col, -1.0, weight)
	ctrl.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## 按最大宽度裁剪文本，超出部分用省略号收尾。
## text_centered 为了居中会把画布撑到文字实际宽度，长文本因此会溢出到屏幕外，
## 调用方需要先过一遍这里做截断。
static func fit_text(text: String, size: int, max_width: float, weight: int = WEIGHT_BODY) -> String:
	if text.is_empty() or max_width <= 0.0:
		return text
	var f: Font = font(weight)
	if f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= max_width:
		return text
	var body: String = text
	while body.length() > 0:
		body = body.substr(0, body.length() - 1)
		if f.get_string_size(body + "…", HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= max_width:
			return body + "…"
	return "…"


static func star_text(stars: int) -> String:
	var n: int = clampi(stars, 0, 3)
	return "★".repeat(n) + "☆".repeat(3 - n)


static func fmt_time(seconds: float) -> String:
	var total: int = int(floor(seconds))
	var minutes: int = floori(float(total) / 60.0)
	return "%d:%02d" % [minutes, total % 60]
