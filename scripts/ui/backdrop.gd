## 暖纸桌游背景：满屏底色 + 主面板 + 标题页品牌图形，纯绘制，不依赖图片资源。
## 作为第一个子节点加入，保证棋盘与 HUD 都压在暖色底板之上。
##
## v2：内容区固定 720 宽、窗口更宽时整体居中（canvas 仍铺满全宽，两侧不留空）；
## 品牌图形与 10×10 点阵由代码画，零新增位图（遵守「白色蒙版 + modulate」的既有契约）。

extends Control

const NPTheme = preload("res://scripts/ui/theme.gd")

var canvas_w: float = 720.0
var canvas_h: float = 1280.0
var visible_w: float = 720.0
var brand: Rect2 = Rect2()
var show_brand: bool = false

## 品牌图形节点：归一化坐标 + 半径档位（1.0 大 / 0.62 小）+ 显示编号
const BRAND_NODES := [
	[0.05, 0.64, 0.62, "1"],
	[0.28, 0.26, 1.0, "2"],
	[0.52, 0.70, 0.62, "3"],
	[0.76, 0.30, 1.0, "4"],
	[0.95, 0.66, 0.62, "5"],
]


func setup(w: float, h: float, vw: float = -1.0, brand_rect: Rect2 = Rect2(), brand_on: bool = false) -> void:
	canvas_w = w
	canvas_h = h
	visible_w = vw if vw > 0.0 else w
	brand = brand_rect
	show_brand = brand_on
	size = Vector2(visible_w, h)
	position = Vector2(0, 0)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	queue_redraw()


## 内容区左偏移：宽屏时 (visible_w - 720) / 2
func content_x() -> float:
	return maxf(0.0, (visible_w - canvas_w) / 2.0)


## 标题页品牌图形只在标题页出现；进游戏后隐藏（棋盘是视觉中心）
func set_title_mode(on: bool) -> void:
	if show_brand == on:
		return
	show_brand = on
	queue_redraw()


func _draw() -> void:
	var w: float = canvas_w
	var h: float = canvas_h
	var x: float = content_x()
	draw_rect(Rect2(0, 0, visible_w, h), NPTheme.color(NPTheme.CANVAS))
	# 面板必须先画：装饰都在面板之上，否则会被不透明的面板色盖掉
	NPTheme.soft_shadow(self, Rect2(x + 16, 16, w - 32, h - 32), 24.0, Vector2(0, 2), 2.0, 1.0)
	NPTheme.box(self, Rect2(x + 16, 16, w - 32, h - 32), 24,
		NPTheme.color(NPTheme.PANEL), NPTheme.color(NPTheme.BORDER), 3.0)
	if show_brand:
		_draw_dots(x)
		_draw_brand(x)


## 10×10 点阵：极淡的纸纹，静止绘制一次，零每帧成本
func _draw_dots(x: float) -> void:
	var cols: int = 10
	var rows: int = 10
	var span: float = canvas_w - 160.0
	var step: float = span / float(cols - 1)
	var outer: float = step * float(rows - 1)
	var ox: float = x + 80.0
	var oy: float = (canvas_h - outer) / 2.0
	for r in range(rows):
		for c in range(cols):
			draw_circle(Vector2(ox + float(c) * step, oy + float(r) * step), 2.0,
				NPTheme.color(NPTheme.BORDER, 0.10))


## 品牌图形：5 个节点 + 折线，金/蓝双色，节点内写编号（示意「连线解谜」本身）
func _draw_brand(_x: float) -> void:
	var r: Rect2 = brand
	if r.size.x <= 0.0 or r.size.y <= 0.0:
		return
	var base_r: float = minf(13.0, r.size.y * 0.135)
	var pts: Array = []
	for nd in BRAND_NODES:
		pts.append(r.position + Vector2(float(nd[0]) * r.size.x, float(nd[1]) * r.size.y))
	# 折线压在圆点之下，只留盘间可见段
	for i in range(pts.size() - 1):
		draw_line(pts[i], pts[i + 1], NPTheme.color(NPTheme.LINE, 0.88), maxf(3.0, base_r * 0.42), true)
	for i in range(BRAND_NODES.size()):
		var nd: Array = BRAND_NODES[i]
		var p: Vector2 = pts[i]
		var rr: float = base_r * float(nd[2])
		draw_circle(p, rr, NPTheme.color(NPTheme.KEY_GOLD))
		draw_arc(p, rr, 0.0, TAU, 28, NPTheme.color(NPTheme.PRIMARY_BG, 0.55), 2.0)
		# 小节点半径只有 0.62 档，字号必须跟着半径走，否则数字顶到圆边
		NPTheme.text_centered(self, p, String(nd[3]), maxi(9, int(round(rr * 1.3))),
			NPTheme.color(NPTheme.PAPER), -1.0, NPTheme.WEIGHT_BOLD)
