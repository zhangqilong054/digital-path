## 暖纸桌游视觉规范（从 number-path/docs/ui-warm-spec.md 移植）
## 集中色板、字体与绘制辅助，避免各控件各写一套。

extends RefCounted

const CANVAS := "#F5EFE2"
const PANEL := "#FBF6EA"
const PAPER := "#FFFDF7"
const TEXT_DARK := "#3A3226"
const TEXT_DIM := "#7A6D57"
const TEXT_MUTED := "#A89C82"
const TEXT_LOCKED := "#9A8F7C"
const BORDER := "#D8CCB2"
const CELL := "#FAF6EC"
const CELL_BORDER := "#9C8E70"
const CLUE_BG := "#F0E4C8"
const LINKED_BG := "#CFE3FF"
const CONFLICT_BG := "#F7C6C6"
const ERROR_BG := "#E74C3C"
const HIGHLIGHT_BG := "#FFF3B8"
const CLUE_TEXT := "#4A3F2A"
const PLAYER_TEXT := "#1F6FEB"
const CONFLICT_TEXT := "#C0392B"
const LINE := "#1F6FEB"
const BTN_BG := "#FFF9EC"
const BTN_BG_OFF := "#EFE8DA"
const BTN_TEXT := "#4A3F2A"
const PRIMARY_BG := "#C9973C"
const PRIMARY_TEXT := "#2E271C"
const BAR_BG := "#E3D9C4"
const BAR_BORDER := "#B4A47F"
const BAR_FILL := "#C9973C"
const HEART_FULL := "#D6443A"
const HEART_EMPTY := "#B8B0A2"
const STAR_GOLD := "#B8862F"
const CURRENT_BG := "#F6E2B0"
const CURRENT_BORDER := "#B8862F"
const KEY_GOLD := "#E6B33C"
const LOCK_GRAY := "#8C8378"
const HINT_ORANGE := "#FF8C1A"
const OVERLAY_DIM := "#1C1710"

static var _font_cache: Font = null


static func color(hex: String, alpha: float = 1.0) -> Color:
	var c := Color(hex)
	c.a = alpha
	return c


## 中文字体：SystemFont 按名称回退，覆盖 Windows 微软雅黑 / Linux / macOS 常见字体。
static func font() -> Font:
	if _font_cache != null:
		return _font_cache
	var f := SystemFont.new()
	f.font_names = PackedStringArray([
		"Microsoft YaHei", "微软雅黑", "Noto Sans CJK SC", "Source Han Sans SC",
		"PingFang SC", "SimHei", "WenQuanYi Micro Hei", "sans-serif",
	])
	_font_cache = f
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


## 水平/垂直都居中的文字。draw_string 的 y 是基线，故加 0.35em 修正。
static func text_centered(
	ctrl: Control, center: Vector2, text: String, size: int, col: Color, width: float = -1.0,
) -> void:
	if text.is_empty():
		return
	var f: Font = font()
	var tw: float = f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var box_w: float = maxf(width, tw + 2.0)
	var pos := Vector2(center.x - box_w / 2.0, center.y + float(size) * 0.35)
	ctrl.draw_string(f, pos, text, HORIZONTAL_ALIGNMENT_CENTER, box_w, size, col)


## 按最大宽度裁剪文本，超出部分用省略号收尾。
## text_centered 为了居中会把画布撑到文字实际宽度，长文本因此会溢出到屏幕外，
## 调用方需要先过一遍这里做截断。
static func fit_text(text: String, size: int, max_width: float) -> String:
	if text.is_empty() or max_width <= 0.0:
		return text
	var f: Font = font()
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
