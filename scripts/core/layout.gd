## 竖屏布局计算（纯函数，不依赖引擎节点）
##
## 源 Cocos 版以画布中心为原点、y 向上；Godot Control 以左上角为原点、y 向下。
## 本文件按「Godot 坐标系」重算等价结果：
##   godot_y = visible_h / 2 - cocos_y
## 因此 topY 在屏幕上方、footerY 在屏幕下方，棋盘 board_y 是中心点。
## Hud 与 GameController 共用同一份坐标，便于 headless 回归测试。

extends RefCounted

const DESIGN_W := 720.0
const DESIGN_H := 1280.0


static func compute_hud_layout(
	visible_w: float, visible_h: float, cols: int, rows: int,
	insets: Dictionary = {"top": 0.0, "bottom": 0.0},
	max_content_w: float = DESIGN_W,
) -> Dictionary:
	var w: float = maxf(1.0, minf(visible_w, max_content_w))
	var top_inset: float = float(insets.get("top", 0.0))
	var bottom_inset: float = float(insets.get("bottom", 0.0))

	var top_margin: float = 28.0
	var top_bar_h: float = 44.0
	var top_y: float = top_inset + top_margin + top_bar_h / 2.0
	var row2_y: float = top_y + 50.0
	var bar_y: float = row2_y + 46.0
	var label_y: float = bar_y + 28.0
	var toast_y: float = label_y + 48.0
	# 气泡半高 22 + 12 安全间距
	var header_bottom: float = toast_y + 34.0

	var footer_h: float = 64.0
	var footer_margin: float = 28.0
	var footer_y: float = visible_h - bottom_inset - footer_margin - footer_h / 2.0
	var footer_top: float = footer_y - footer_h / 2.0 - 20.0

	var cell_by_width: int = int(floor((w - 48.0) / float(cols)))
	# 上下各留 32px 给统计条 / 操作提示，避免它们压住棋盘首末行
	var cell_by_height: int = int(floor((footer_top - header_bottom - 64.0) / float(rows)))
	var cell: int = maxi(28, mini(64, mini(cell_by_width, cell_by_height)))
	var board_y: float = roundf((header_bottom + footer_top) / 2.0)
	var half_h: float = rows * cell / 2.0

	return {
		"w": w,
		"h": visible_h,
		"top_y": top_y,
		"row2_y": row2_y,
		"bar_y": bar_y,
		"label_y": label_y,
		"toast_y": toast_y,
		"footer_y": footer_y,
		"bar_w": w - 64.0,
		"cell": cell,
		"board_y": board_y,
		"header_bottom": header_bottom,
		"footer_top": footer_top,
		"board_top": board_y - half_h,
		"board_bottom": board_y + half_h,
	}
