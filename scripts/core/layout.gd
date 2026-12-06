## 竖屏布局计算（纯函数，不依赖引擎节点）
##
## 源 Cocos 版以画布中心为原点、y 向上；Godot Control 以左上角为原点、y 向下。
## 本文件按「Godot 坐标系」重算等价结果：
##   godot_y = visible_h / 2 - cocos_y
## 因此 topY 在屏幕上方、footerY 在屏幕下方，棋盘 board_y 是中心点。
## Hud 与 GameController 共用同一份坐标，便于 headless 回归测试。
##
## v2（视觉升级）：顶区从 7 条带压到 3 条带，256 → 180；
## toast 不再预留槽位（改浮层，压在进度说明上），省下的高度直接还给棋盘。
## 字段只增不删；`x` 是内容区左偏移，供宽屏居中（UI 固定 720 宽）。

extends RefCounted

const DESIGN_W := 720.0

## 最小支持窗口尺寸 360×640（覆盖 2014 年以来的低端 Android 机型）。
## 360 宽时宽度档给 cell 31；640 高时高度档只给 29（(640−112−180−56)/10 = 29.2），
## 所以 360×640 的实际上限是 **29**，360×800 才回到 31。两者都按「按住拖动」设计可用。
## 这不是「44px 触控达标」的声明：10 列下 44px 需要 488 宽，本玩法靠拖动而非离散点击，
## 29–31px 在 360 宽真机上约 8.1–8.6mm，误触代价由错误扣心承担。见 docs/design.md §3.12。
const MIN_W := 360.0
const MIN_H := 640.0
## 最小支持尺寸下允许的最小格子（29 来自 640 高时的高度档，不是拍脑袋定的）
const MIN_CELL := 29

## 标题页竖向块：标题 58 + 20 + 副标题 22 + 32 + 品牌图 96 + 32 + 说明 18 + 40 + 主按钮 96 + 20 + 次按钮 64
const TITLE_BLOCK_H := 498.0
const BRAND_W := 220.0
const BRAND_H := 96.0


static func compute_hud_layout(
	visible_w: float, visible_h: float, cols: int, rows: int,
	insets: Dictionary = {"top": 0.0, "bottom": 0.0},
	max_content_w: float = DESIGN_W,
) -> Dictionary:
	var w: float = maxf(1.0, minf(visible_w, max_content_w))
	var top_inset: float = float(insets.get("top", 0.0))
	var bottom_inset: float = float(insets.get("bottom", 0.0))
	# 内容区固定 720 宽；窗口更宽时整体居中，两侧由 backdrop 补底色
	var x: float = maxf(0.0, (visible_w - w) / 2.0)

	# 顶区 3 条带：标题栏 44 / 状态栏 40 / 进度 16 + 说明 24
	var top_margin: float = 24.0
	var top_bar_h: float = 44.0
	var top_y: float = top_inset + top_margin + top_bar_h / 2.0
	var row2_y: float = top_y + 44.0
	var bar_y: float = row2_y + 40.0
	var label_y: float = bar_y + 24.0
	# 说明文字半高 9 + 17 净空
	var header_bottom: float = label_y + 26.0
	# toast 是浮层，不占 header：中心落在进度说明下方 16px，高 40
	var toast_y: float = label_y + 16.0
	var toast_h: float = 40.0

	# 底栏 68 高、外边距 24：footer_top 与旧版（64 高 / 28 边距）保持同为 h-112
	var footer_h: float = 68.0
	var footer_margin: float = 24.0
	var footer_y: float = visible_h - bottom_inset - footer_margin - footer_h / 2.0
	var footer_top: float = footer_y - footer_h / 2.0 - 20.0

	var cell_by_width: int = int(floor((w - 48.0) / float(cols)))
	# 上下各留 28 的净空（统计条已移进状态栏，此处不再需要 32）
	var cell_by_height: int = int(floor((footer_top - header_bottom - 56.0) / float(rows)))
	var cell: int = maxi(28, mini(64, mini(cell_by_width, cell_by_height)))
	var board_y: float = roundf((header_bottom + footer_top) / 2.0)
	var half_h: float = rows * cell / 2.0

	# 标题页：整块居中，品牌图不再是写死的 h*0.36
	var tb_top: float = roundf((visible_h - TITLE_BLOCK_H) / 2.0)
	var cy: float = tb_top
	var title_y: float = cy + 29.0
	cy += 58.0 + 20.0
	var title_sub_y: float = cy + 11.0
	cy += 22.0 + 32.0
	var title_brand_y: float = cy
	cy += BRAND_H + 32.0
	var title_caption_y: float = cy + 9.0
	cy += 18.0 + 40.0
	var title_btn_y: float = cy + 48.0
	cy += 96.0 + 20.0
	var title_btn2_y: float = cy + 32.0

	var brand_w: float = minf(BRAND_W, maxf(120.0, w - 80.0))

	return {
		"w": w,
		"h": visible_h,
		"x": x,
		"top_y": top_y,
		"row2_y": row2_y,
		"bar_y": bar_y,
		"label_y": label_y,
		"toast_y": toast_y,
		"toast_h": toast_h,
		"footer_y": footer_y,
		"footer_h": footer_h,
		"bar_w": w - 40.0,
		"cell": cell,
		"board_y": board_y,
		"header_bottom": header_bottom,
		"footer_top": footer_top,
		"board_top": board_y - half_h,
		"board_bottom": board_y + half_h,
		"title_y": title_y,
		"title_sub_y": title_sub_y,
		"brand_y": title_brand_y,
		"brand_w": brand_w,
		"brand_h": BRAND_H,
		"title_caption_y": title_caption_y,
		"title_btn_y": title_btn_y,
		"title_btn2_y": title_btn2_y,
	}
